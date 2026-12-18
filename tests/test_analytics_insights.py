from datetime import datetime, timezone
from unittest.mock import Mock

import pytest
import requests

from scripts import analytics_insights as review


END = datetime(2026, 12, 6, tzinfo=timezone.utc)
VERSION = "2.20.2"


def envelope(n=100, current=2500, baseline=1000, variance=10000, days=7):
    return {
        "schema_version": 1, "complete": True, "version": VERSION, "end": "2026-12-06",
        "groups": [
            {"platform": "android", "period": period, "metric": review.METRIC,
             "n": n, "days": days, "mean_ms": mean, "variance_ms2": variance}
            for period, mean in (("current", current), ("baseline", baseline))
        ],
    }


def findings(data=None, thresholds=None):
    return review.insights(review.validate_aggregates(data or envelope(), VERSION, END),
                           thresholds or review.Thresholds())


def content():
    platform, current, baseline = findings()[0]
    return review.issue_content(platform, VERSION, current, baseline,
                                review.windows(END), review.Thresholds())


def test_complete_utc_windows():
    start, middle, end = review.windows(END.replace(hour=23, minute=59))
    assert (start.date().isoformat(), middle.date().isoformat(), end.date().isoformat()) == (
        "2026-11-22", "2026-11-29", "2026-12-06")


def test_supported_material_regression():
    assert len(findings()) == 1
    assert findings(envelope(n=99)) == []
    assert findings(envelope(days=2)) == []
    assert findings(envelope(current=1999)) == []
    assert findings(envelope(current=10500, baseline=10000)) == []
    assert findings(envelope(current=2500, baseline=3000)) == []
    assert findings(envelope(baseline=0)) == []
    assert findings(envelope(variance=1e10)) == []
    assert findings(thresholds=review.Thresholds(absolute_ms=2000)) == []


@pytest.mark.parametrize("kwargs", [
    {"min_samples": 9}, {"min_samples": 100001}, {"relative": float("nan")},
    {"relative": float("inf")}, {"relative": 0}, {"absolute_ms": 99},
    {"min_days": 0}, {"min_days": 8},
])
def test_invalid_thresholds(kwargs):
    with pytest.raises(review.ReviewUnavailable):
        review.Thresholds(**kwargs)


@pytest.mark.parametrize("field,value", [
    ("complete", False), ("complete", None), ("schema_version", 2),
    ("version", "candidate"), ("end", "2026-12-05"), ("groups", None),
])
def test_incomplete_envelope_blocks_issues(field, value):
    data = envelope()
    data[field] = value
    with pytest.raises(review.ReviewUnavailable):
        findings(data)


@pytest.mark.parametrize("field,value", [
    ("n", 9), ("n", True), ("n", 200001), ("days", 0),
    ("platform", "private-device"), ("metric", "raw_error"),
    ("mean_ms", "secret"), ("mean_ms", float("nan")), ("variance_ms2", -1),
])
def test_privacy_and_invalid_groups_fail_closed(field, value):
    data = envelope()
    data["groups"][0][field] = value
    with pytest.raises(review.ReviewUnavailable):
        findings(data)


def test_missing_baseline_no_data_and_duplicate_group():
    data = envelope()
    data["groups"] = []
    assert findings(data) == []
    data["groups"] = envelope()["groups"][:1]
    assert findings(data) == []
    data["groups"] *= 2
    with pytest.raises(review.ReviewUnavailable):
        findings(data)


def test_only_projected_safe_data_reaches_public_issue():
    data = envelope()
    for row in data["groups"]:
        row.update(event_data={"stack": "PRIVATE_STACK"}, device_id="PRIVATE_DEVICE",
                   country="PRIVATE_LOCATION", url="PRIVATE_URL", error="PRIVATE_ERROR")
    groups = review.validate_aggregates(data, VERSION, END)
    platform, current, baseline = review.insights(groups, review.Thresholds())[0]
    marker, title, body = review.issue_content(
        platform, VERSION, current, baseline, review.windows(END), review.Thresholds())
    assert "PRIVATE" not in title + body
    assert "100 observations" in body and "NOT users" in body
    assert "Hypothesis (unconfirmed)" in body
    assert "Baseline:" in body and "Success metric" in body
    assert review.fingerprint("android", VERSION) in marker
    assert review.fingerprint("web", VERSION) not in marker


def test_create_update_and_idempotent_no_comments():
    github = Mock()
    marker, title, body = content()
    assert review.reconcile(github, [], marker, title, body) == "created"
    github.call.assert_called_once_with("POST", "/issues", json={"title": title, "body": body})
    github.reset_mock()
    issue = {"number": 42, "state": "open", "title": title, "body": body}
    assert review.reconcile(github, [issue], marker, title, body) == "unchanged"
    github.call.assert_not_called()
    issue["body"] = marker + "\nold safe evidence"
    assert review.reconcile(github, [issue], marker, title, body) == "updated"
    github.call.assert_called_once_with("PATCH", "/issues/42", json={"body": body})


@pytest.mark.parametrize("state", ["open", "closed"])
def test_human_and_closed_evidence_deduplicated(state):
    github = Mock()
    marker, title, body = content()
    existing = [{"number": 1, "state": state,
                 "title": "Android first-frame latency regression",
                 "body": "Observed in version 2.20.2 with comparable windows"}]
    assert review.reconcile(github, existing, marker, title, body) == "unchanged"
    github.call.assert_not_called()
    existing[0].update(title=title, body=body, state="closed")
    assert review.reconcile(github, existing, marker, title, body) == "unchanged"
    github.call.assert_not_called()


def test_issue_inventory_paginated_all_states_and_cap_detection():
    github = review.GitHub("test-placeholder")
    github.call = Mock(side_effect=[
        [{"number": n, "state": "closed"} for n in range(100)], [],
    ])
    assert len(github.issues()) == 100
    assert github.call.call_args_list[0].kwargs["params"]["state"] == "all"
    assert github.call.call_args_list[1].kwargs["params"]["page"] == 2
    github.call = Mock(return_value=[{"number": n} for n in range(100)])
    with pytest.raises(review.ReviewUnavailable, match="truncated"):
        github.issues()
    assert github.call.call_count == 50


def test_release_is_published_not_candidate():
    github = review.GitHub("test-placeholder")
    baseline_start = review.windows(END)[0]
    release = {"tag_name": "v2.20.2", "draft": False, "prerelease": False,
               "published_at": "2026-11-01T00:00:00Z"}
    github.call = Mock(return_value=release)
    assert github.shipped_release(baseline_start) == VERSION
    release["published_at"] = "2026-12-01T00:00:00Z"
    with pytest.raises(review.ReviewUnavailable, match="comparable"):
        github.shipped_release(baseline_start)
    release.update(published_at="2026-11-01T00:00:00Z", prerelease=True)
    with pytest.raises(review.ReviewUnavailable):
        github.shipped_release(baseline_start)


def test_rpc_is_read_only_bounded_and_never_selects_raw_fields(monkeypatch):
    mocked = Mock(return_value=envelope())
    monkeypatch.setattr(review, "request", mocked)
    assert review.fetch_aggregates("https://example.supabase.co", "test-placeholder",
                                   VERSION, END) == envelope()
    args, kwargs = mocked.call_args
    assert args[0] == "GET" and args[1].endswith("/rpc/analytics_insights_v1")
    assert args[2]["Authorization"] == "Bearer " + "test-placeholder"
    assert kwargs["params"] == {"p_version": VERSION, "p_end": "2026-12-06"}
    with pytest.raises(review.ReviewUnavailable):
        review.fetch_aggregates("http://localhost", "test-placeholder", VERSION, END)


def test_remote_failure_does_not_leak_or_retry(monkeypatch, capsys):
    mocked = Mock(side_effect=requests.RequestException("PRIVATE_RESPONSE"))
    monkeypatch.setattr(review.requests, "request", mocked)
    with pytest.raises(review.ReviewUnavailable) as exc:
        review.request("GET", "https://example.supabase.co", {})
    assert "PRIVATE" not in str(exc.value)
    assert mocked.call_count == 1
    assert capsys.readouterr().out == ""


def trusted(monkeypatch):
    for name, value in {
        "GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": review.REPOSITORY,
        "GITHUB_REF": "refs/heads/master", "GH_TOKEN": "test-placeholder",
        "SUPABASE_URL": "https://example.supabase.co",
        "SUPABASE_SERVICE_ROLE_KEY": "test-placeholder",
    }.items():
        monkeypatch.setenv(name, value)


def test_no_insight_run_never_reads_or_writes_issues(monkeypatch):
    trusted(monkeypatch)
    github = Mock()
    github.shipped_release.return_value = VERSION
    monkeypatch.setattr(review, "GitHub", Mock(return_value=github))

    def fetch(url, key, version, end):
        data = envelope(current=1000)
        data["end"] = end.date().isoformat()
        return data

    monkeypatch.setattr(review, "fetch_aggregates", fetch)
    assert "No issues" in review.run()
    github.issues.assert_not_called()
    github.call.assert_not_called()


def test_untrusted_ref_and_invalid_input_make_no_requests(monkeypatch):
    trusted(monkeypatch)
    mocked = Mock()
    monkeypatch.setattr(review.requests, "request", mocked)
    monkeypatch.setenv("GITHUB_REF", "refs/heads/untrusted")
    with pytest.raises(review.ReviewUnavailable):
        review.run()
    monkeypatch.setenv("GITHUB_REF", "refs/heads/master")
    monkeypatch.setenv("MIN_SAMPLES", "$(untrusted)")
    with pytest.raises(review.ReviewUnavailable):
        review.run()
    mocked.assert_not_called()


@pytest.mark.parametrize("complete", [False, None])
def test_incomplete_run_never_reads_or_writes_issues(monkeypatch, complete):
    trusted(monkeypatch)
    github = Mock()
    github.shipped_release.return_value = VERSION
    monkeypatch.setattr(review, "GitHub", Mock(return_value=github))

    def fetch(url, key, version, end):
        data = envelope()
        data.update(end=end.date().isoformat(), complete=complete)
        return data

    monkeypatch.setattr(review, "fetch_aggregates", fetch)
    with pytest.raises(review.ReviewUnavailable, match="incomplete"):
        review.run()
    github.issues.assert_not_called()
    github.call.assert_not_called()


def test_no_insight_reasons_and_unverified_platforms():
    thresholds = review.Thresholds()
    assert "privacy-suppressed" in review.no_insight_reason({}, thresholds)
    groups = review.validate_aggregates(envelope(n=10), VERSION, END)
    assert "insufficient" in review.no_insight_reason(groups, thresholds)
    groups.pop(("android", "baseline"))
    assert "missing" in review.no_insight_reason(groups, thresholds)
    data = envelope()
    for row in data["groups"]:
        row["platform"] = "windows"
    assert findings(data) == []


def test_public_summary_never_contains_unknown_exception(monkeypatch, capsys, tmp_path):
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(tmp_path / "summary"))
    monkeypatch.setattr(review, "run", Mock(side_effect=RuntimeError("PRIVATE_STACK")))
    assert review.main() == 1
    assert "PRIVATE" not in capsys.readouterr().out
    assert "PRIVATE" not in (tmp_path / "summary").read_text()


def test_successful_mocked_review_creates_only_safe_issue(monkeypatch):
    trusted(monkeypatch)
    github = Mock()
    github.shipped_release.return_value = VERSION
    github.issues.return_value = []
    monkeypatch.setattr(review, "GitHub", Mock(return_value=github))

    def fetch(url, key, version, end):
        data = envelope()
        data["end"] = end.date().isoformat()
        return data

    monkeypatch.setattr(review, "fetch_aggregates", fetch)
    summary = review.run()
    assert "issue created" in summary
    github.issues.assert_called_once()
    assert github.call.call_count == 1
    assert github.call.call_args.args == ("POST", "/issues")
    assert "Hypothesis (unconfirmed)" in github.call.call_args.kwargs["json"]["body"]
