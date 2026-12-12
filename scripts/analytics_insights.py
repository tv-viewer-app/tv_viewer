#!/usr/bin/env python3
"""Aggregate-only analytics review. Credentials are consumed only in trusted Actions."""

import hashlib
import math
import os
import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path

import requests


REPOSITORY = "tv-viewer-app/tv_viewer"
PLATFORMS = {"android", "ios", "windows", "linux", "macos", "web"}
INSTRUMENTED_PLATFORMS = {"android", "ios", "web"}
VERSION = re.compile(r"[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}")
METRIC = "stream_to_first_frame"


class ReviewUnavailable(Exception):
    """Fail closed without exposing remote response bodies or request credentials."""


@dataclass(frozen=True)
class Thresholds:
    min_samples: int = 100
    relative: float = 0.25
    absolute_ms: int = 1000
    min_days: int = 3

    def __post_init__(self):
        if (type(self.min_samples) is not int or not 10 <= self.min_samples <= 100000
                or not math.isfinite(self.relative) or not 0.05 <= self.relative <= 5
                or type(self.absolute_ms) is not int or not 100 <= self.absolute_ms <= 60000
                or type(self.min_days) is not int or not 1 <= self.min_days <= 7):
            raise ReviewUnavailable("Invalid threshold configuration; no issues created.")


def windows(now):
    end = now.astimezone(timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)
    return end - timedelta(days=14), end - timedelta(days=7), end


def request(method, url, headers, **kwargs):
    try:
        response = requests.request(method, url, headers=headers, timeout=(10, 45),
                                    allow_redirects=False, **kwargs)
        if not 200 <= response.status_code < 300:
            raise ReviewUnavailable("Remote request unavailable; no further issue writes.")
        return response.json()
    except (requests.RequestException, ValueError):
        raise ReviewUnavailable("Remote request unavailable; no further issue writes.") from None


class GitHub:
    def __init__(self, token):
        self.headers = {"Authorization": "Bearer " + token,
                        "Accept": "application/vnd.github+json",
                        "X-GitHub-Api-Version": "2022-11-28"}
        self.base = f"https://api.github.com/repos/{REPOSITORY}"

    def call(self, method, path, **kwargs):
        return request(method, self.base + path, self.headers, **kwargs)

    def shipped_release(self, baseline_start):
        release = self.call("GET", "/releases/latest")
        version = release.get("tag_name", "").removeprefix("v")
        if (not VERSION.fullmatch(version) or release.get("draft") is not False
                or release.get("prerelease") is not False):
            raise ReviewUnavailable("Latest shipped release could not be verified; no issues created.")
        try:
            published = datetime.fromisoformat(release["published_at"].replace("Z", "+00:00"))
            if published > baseline_start:
                raise ReviewUnavailable(
                    "Latest shipped release lacks two complete comparable windows; no issues created.")
        except (KeyError, TypeError, ValueError):
            raise ReviewUnavailable("Release publication date unavailable; no issues created.") from None
        return version

    def issues(self):
        result = []
        # Fetch all states before any writes; never treat a capped listing as complete.
        for page in range(1, 51):
            batch = self.call("GET", "/issues",
                              params={"state": "all", "per_page": 100, "page": page,
                                      "sort": "created", "direction": "asc"})
            if not isinstance(batch, list):
                raise ReviewUnavailable("Issue inventory incomplete; no issues created.")
            result.extend(item for item in batch if "pull_request" not in item)
            if len(batch) < 100:
                return result
        raise ReviewUnavailable("Issue inventory truncated; no issues created.")


def fetch_aggregates(url, key, version, end):
    # No table/raw-report endpoint; a single bounded JSON envelope avoids row-cap pagination.
    if not re.fullmatch(r"https://[a-z0-9]+\.supabase\.co", url):
        raise ReviewUnavailable("Invalid analytics endpoint; no issues created.")
    headers = {"apikey": key, "Authorization": "Bearer " + key}
    return request("GET", url + "/rest/v1/rpc/analytics_insights_v1", headers,
                   params={"p_version": version, "p_end": end.date().isoformat()})


def validate_aggregates(data, version, end):
    if (not isinstance(data, dict) or data.get("schema_version") != 1
            or data.get("complete") is not True or data.get("version") != version
            or data.get("end") != end.date().isoformat()
            or not isinstance(data.get("groups"), list) or len(data["groups"]) > 12):
        raise ReviewUnavailable("Analytics incomplete, invalid or RPC not deployed; no issues created.")
    groups = {}
    for row in data["groups"]:
        if not isinstance(row, dict):
            raise ReviewUnavailable("Invalid aggregate response; no issues created.")
        platform, period = row.get("platform"), row.get("period")
        n, days = row.get("n"), row.get("days")
        mean, variance = row.get("mean_ms"), row.get("variance_ms2")
        if (platform not in PLATFORMS or period not in {"current", "baseline"}
                or row.get("metric") != METRIC
                or type(n) is not int or not 10 <= n <= 200000
                or type(days) is not int or not 1 <= days <= 7
                or type(mean) not in (int, float) or not math.isfinite(mean)
                or not 0 <= mean <= 3600000
                or type(variance) not in (int, float) or not math.isfinite(variance)
                or not 0 <= variance <= 3600000 ** 2
                or (platform, period) in groups):
            raise ReviewUnavailable("Unsafe or invalid aggregate group; no issues created.")
        # Re-project: unknown fields can never reach public output.
        groups[platform, period] = {"n": n, "days": days, "mean": mean, "variance": variance}
    return groups


def insights(groups, thresholds):
    findings = []
    for platform in sorted(INSTRUMENTED_PLATFORMS):
        current, baseline = groups.get((platform, "current")), groups.get((platform, "baseline"))
        if not current or not baseline:
            continue
        if any(g["n"] < thresholds.min_samples or g["days"] < thresholds.min_days
               for g in (current, baseline)):
            continue
        delta = current["mean"] - baseline["mean"]
        uncertainty = 3 * math.sqrt(current["variance"] / current["n"]
                                    + baseline["variance"] / baseline["n"])
        if (baseline["mean"] > 0 and delta >= thresholds.absolute_ms
                and delta / baseline["mean"] >= thresholds.relative and delta > uncertainty):
            findings.append((platform, current, baseline))
    return findings


def fingerprint(platform, version):
    return hashlib.sha256(f"analytics-insights-v1:{METRIC}:{platform}:{version}".encode()).hexdigest()


def issue_content(platform, version, current, baseline, dates, thresholds):
    start, middle, end = dates
    marker = f"<!-- analytics-insights:{fingerprint(platform, version)} -->"
    title = f"Analytics insight: {METRIC} on {platform} v{version}"
    body = f"""{marker}
## Measurement
Opt-in telemetry for shipped v{version}, {platform}; mean successful-play first-frame latency.
Baseline: [{start.date()}, {middle.date()}) UTC; current: [{middle.date()}, {end.date()}) UTC.
Baseline: {baseline['n']} observations, {baseline['mean']:.0f} ms mean.
Current: {current['n']} observations, {current['mean']:.0f} ms mean.
Denominator: valid first-frame measurements, NOT users or all playback attempts.

## Why an application update may be justified
Increase exceeds both {thresholds.absolute_ms} ms and {thresholds.relative:.0%},
with at least {thresholds.min_samples} measurements across {thresholds.min_days} days in each window,
and exceeds three estimated standard errors of the difference.
This is an investigation signal, not causal proof or assigned severity.

## Limitations and hypothesis
**Hypothesis (unconfirmed):** player initialization or source fallback may have become slower.
Repeated observations are not independent users; opt-in selection, successful-play selection,
network/source mix, delayed uploads and client-clock error can bias the comparison.
Failed plays are excluded. No exact reproduction or confirmed process termination is inferred.
Activation, retention and failure rates require separately validated denominators.

## Likely code areas
`flutter_app/lib/screens/player_screen.dart` and
`flutter_app/lib/services/analytics_service.dart` for mobile instrumentation;
`web/static/index.html` (`startStream`) and `web/server.py` for web instrumentation.
Mobile timing includes source fallback; web timing starts anew for each source.

## Acceptance criteria / tests
- Validate timing boundaries and once-per-success measurement using mocked player callbacks.
- Profile initialization and fallback with controlled streams before confirming the hypothesis.
- Add a regression test for any confirmed application bottleneck; preserve analytics opt-in.
- Do not alter collection, RLS or database permissions as an implicit fix.

## Success metric
After a reviewed fix ships, compare two complete seven-day windows with the same sample gates:
mean successful-play latency should return within {thresholds.absolute_ms} ms AND
{thresholds.relative:.0%} of this baseline, without worsening separately measured playback outcomes.
"""
    return marker, title, body


def reconcile(github, existing, marker, title, body):
    matches = [item for item in existing if marker in (item.get("body") or "")
               or item.get("title") == title]
    if matches:
        # Closed evidence is never reopened; ambiguous duplicates are never updated.
        if len(matches) == 1 and matches[0]["state"] == "open" and marker in (matches[0].get("body") or ""):
            if matches[0]["body"] != body:
                github.call("PATCH", f"/issues/{int(matches[0]['number'])}", json={"body": body})
                return "updated"
        return "unchanged"
    # A pre-existing human issue with the same metric/platform/version is sufficient to abstain.
    platform, version = title.split(" on ")[1].split(" v")

    def same_evidence(item):
        text = (item.get("title", "") + "\n" + (item.get("body") or "")).lower()
        return ((METRIC in text or "first-frame" in text or "first frame" in text)
                and re.search(rf"\b{re.escape(platform)}\b", text)
                and re.search(rf"(?<![\d.]){re.escape(version)}(?![\d.])", text))

    if any(same_evidence(item) for item in existing):
        return "unchanged"
    github.call("POST", "/issues", json={"title": title, "body": body})
    return "created"


def no_insight_reason(groups, thresholds):
    pairs = [(groups.get((platform, "current")), groups.get((platform, "baseline")))
             for platform in INSTRUMENTED_PLATFORMS]
    comparable = [(current, baseline) for current, baseline in pairs if current and baseline]
    if not groups:
        return "No issues: no data or all groups privacy-suppressed."
    if not comparable:
        return "No issues: missing comparable baseline/current groups or unverified instrumentation."
    if not any(all(g["n"] >= thresholds.min_samples and g["days"] >= thresholds.min_days
                   for g in pair) for pair in comparable):
        return "No issues: insufficient measurements or observed days in comparable windows."
    return "No issues: no material supported regression (thresholds, noise or zero-baseline gate)."


def run():
    if (os.environ.get("GITHUB_ACTIONS") != "true"
            or os.environ.get("GITHUB_REPOSITORY") != REPOSITORY
            or os.environ.get("GITHUB_REF") != "refs/heads/master"):
        raise ReviewUnavailable("Review requires trusted master GitHub Actions; no issues created.")
    try:
        thresholds = Thresholds(
            min_samples=int(os.environ.get("MIN_SAMPLES") or "100"),
            relative=float(os.environ.get("RELATIVE_REGRESSION") or "0.25"),
            absolute_ms=int(os.environ.get("ABSOLUTE_REGRESSION_MS") or "1000"),
            min_days=int(os.environ.get("MIN_ACTIVE_DAYS") or "3"))
    except ValueError:
        raise ReviewUnavailable("Invalid threshold configuration; no issues created.") from None
    key, url, token = (os.environ.get(name, "") for name in
                       ("SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_URL", "GH_TOKEN"))
    if not all((key, url, token)):
        raise ReviewUnavailable("Trusted workflow credentials unavailable; live analysis pending.")
    dates = windows(datetime.now(timezone.utc))
    github = GitHub(token)
    version = github.shipped_release(dates[0])
    groups = validate_aggregates(fetch_aggregates(url, key, version, dates[2]), version, dates[2])
    findings = insights(groups, thresholds)
    summary = [
        "Aggregate-only analytics review; no raw telemetry retrieved.",
        "Failure rates, reliability, activation and retention skipped: validated denominators/cohorts unavailable.",
        "app_crash events are not confirmed process terminations.",
    ]
    if not findings:
        summary.append(no_insight_reason(groups, thresholds))
        return "\n".join(summary)
    existing = github.issues()
    for platform, current, baseline in findings:
        marker, title, body = issue_content(platform, version, current, baseline, dates, thresholds)
        status = reconcile(github, existing, marker, title, body)
        summary.append(f"{METRIC}, {platform}, v{version}: issue {status}.")
    return "\n".join(summary)


def main():
    try:
        message = run()
        code = 0
    except ReviewUnavailable as exc:
        message, code = str(exc), 1
    except Exception:
        # Never print exception text, HTTP bodies, or stacks from privileged requests.
        message, code = "Review unavailable; incomplete analysis, no further issue writes.", 1
    print(message)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with Path(summary).open("a", encoding="utf-8") as handle:
            handle.write(message + "\n")
    return code


if __name__ == "__main__":
    raise SystemExit(main())
