#!/usr/bin/env python3
"""Weekly, bounded backlog review without executing customer-supplied content."""
import argparse
import hashlib
import json
import os
import subprocess
import sys

try:
    from scripts.find_channels import parse_issue_body
except ModuleNotFoundError:
    from find_channels import parse_issue_body

MARKER = "<!-- tv-viewer-backlog-review:"
REPO = "tv-viewer-app/tv_viewer"
TRUSTED = {"github-actions[bot]", "arielsaghiv"}
MAINTAINER_MARKER = "<!-- tv-viewer-maintainer-review:"
MAX_ISSUES = 100
MAX_COMMENT_PAGES = 3
MAX_WRITES = 5


def plan(issue, comments=()):
    number = issue["number"]
    labels = {label["name"] for label in issue.get("labels", [])}
    text = ((issue.get("title") or "") + "\n" + (issue.get("body") or "")).lower()
    if number == 325:
        return (
            "Larger Android TV remote-navigation project, not a catalog correction. "
            "Scope: visible focus and deterministic D-pad traversal across browsing, "
            "filters, dialogs, scrolling and playback controls; selection and Back "
            "must work without touch or a mouse. Validate focus restoration after "
            "navigation and playback on an Android TV emulator and physical remote. "
            "Likely areas: Flutter screens, focus handling and player controls. "
            "Completion requires focused widget tests and a device acceptance pass; "
            "localization or unrelated UI changes do not establish completion."
        )
    if number == 294:
        return (
            "Published v2.26.0 release notes include scanning a fixed "
            "snapshot of the filtered channels and merge partial health by URL during "
            "refresh. Seven production-provider regression tests cover scope changes, "
            "mid-scan refresh, persistence, cancellation/restart, empty results, "
            "failed checks, alternate streams and disposal during persistence. "
            "Existing timing failures also reproduce on unchanged baseline code; "
            "confirm the reported behavior on v2.26.0 before resolving this ticket. "
            "Publication alone does not establish device/performance acceptance."
        )
    if "socks5" in text:
        return (
            "Architecture review required: remote DNS and proxy routing must cover "
            "catalogs, playlists, media segments, redirects, keys and every player "
            "backend. Browser platforms cannot offer the same routing guarantee. "
            "Plan platform-specific feasibility and DNS/traffic leak tests first; "
            "do not claim leak-free support or weaken TLS verification."
        )
    if number == 303 or "screenshot" in text:
        return (
            "Plan: capture current Android browsing, playback and settings screens "
            "with public demo content and no personal data; add genuine phone images "
            "to F-Droid fastlane metadata and link them from the README. Existing "
            "browser-store artwork is not evidence of the Android interface."
        )
    if number == 305:
        return (
            "Split review required: validate broadcaster-authorized public HLS entries "
            "individually, with country/category and official-site metadata. Do not "
            "import DRM keys, private-network EPG URLs or YouTube watch pages as HLS. "
            "Test stream availability and authorization before proposing catalog changes."
        )
    if number == 300:
        return (
            "Broadcaster supplied two public video HLS channels, including Radioo "
            "(not audio-only). Plan short manifest/decode checks and preserve official "
            "website attribution. Reconcile the latest broadcaster/maintainer distribution capacity "
            "updates before global promotion; the original pilot limits are superseded. "
            "No catalog addition or unlimited-capacity claim has been made."
        )
    if number == 313:
        return (
            "Published v2.26.0 release notes include Air Connect TV in both "
            "desktop/web custom channels and Android priority sources, categorized as "
            "French video music (not audio-only radio). On 2026-11-02 its broadcaster "
            "subdomain served a public HLS manifest and passed a two-second H.264/AAC "
            "decode check at 1024x576, 25 fps. This is not a long-term availability "
            "guarantee or proof of current playback availability; confirm the "
            "published version before resolving the request."
        )
    if number == 314:
        return (
            "Deferred after a bounded check on 2026-11-02: the submitted manifest "
            "returned HTTP 404. The request describes intermittent broadcasts, so "
            "this is not evidence that the channel is permanently unavailable. "
            "An official current source and a successful playback check are needed "
            "before adding it. No broken entry has been shipped."
        )
    if "youtube" in text or "japantv.app" in text:
        return (
            "Player capability request, not a direct HLS channel addition. Plan an "
            "official embedded-player or external-player route with clear platform "
            "support and provider-policy checks. Do not scrape temporary playback "
            "URLs. Related requests: #293 and #306; neither is marked resolved."
        )
    if "channel-request" in labels:
        named = bool(parse_issue_body(issue.get("body") or "").channels)
        # A structured human clarification can fill a missing field. Never copy
        # the text into a public plan or treat URLs/instructions as commands.
        for comment in comments:
            user = comment.get("user", {})
            if user.get("type") == "User" and user.get("login") not in TRUSTED:
                named = named or bool(parse_issue_body(comment.get("body") or "").channels)
        if not named:
            return (
                "The original form supplies no channel names. The optional-field "
                "placeholder is absent data, not a channel to search; a country or "
                "genre selection alone cannot establish missing broadcaster identity. "
                "Please provide specific broadcaster names and official, authorized "
                "public playback links (and regional restrictions where applicable). "
                "Acceptance: verify each exact broadcaster, permission and a bounded "
                "playback check before a maintainer-reviewed catalog proposal. "
                "No unrelated matches, catalog additions or completed fixes are claimed."
            )
        return (
            "Plan: verify the official broadcaster source and public manifest, then "
            "perform a short bounded playback check and submit a catalog-only change "
            "with country, language and media type. Availability alone does not prove "
            "redistribution permission. Intermittent broadcasts need an offline label, "
            "not removal after one failed check. No addition is claimed yet."
        )
    if "sanitized diagnostic report" in text:
        if "formatexception" in text:
            action = (
                "Reproduce empty/truncated JSON at network and cache boundaries; "
                "retain valid cached data and show a recoverable error."
            )
        elif "rangeerror" in text:
            action = (
                "Reproduce short/empty strings and lists at parsing/display boundaries; "
                "identify the application frame before changing index or substring logic."
            )
        elif "filesystemexception" in text:
            action = (
                "Test low-storage cache writes, interrupted writes and recovery; "
                "preserve existing valid files and surface a recoverable storage error."
            )
        elif "handshakeexception" in text:
            action = (
                "Test expired/untrusted certificates, offline recovery and failover; "
                "keep TLS verification enabled. Related reports: #297 and #298."
            )
        elif "renderflex" in text:
            action = (
                "Reproduce small-height landscape layouts and enlarged text; "
                "verify scrolling and bounded layout instead of hiding overflow."
            )
        else:
            action = (
                "Reproduce lifecycle/navigation races and missing optional data; "
                "use the first redacted application frame to locate the null assertion. "
                "Related reports: #281, #295 and #296."
            )
        return (
            "Evidence-limited diagnostic review: this report records an exception, "
            "not confirmed process termination. " + action + " Request only redacted "
            "application frames, version and reproduction steps; never raw logs or "
            "identifiers. Historical occurrence counts do not establish current severity. "
            "Keep open pending reproduction and a regression test."
        )
    return (
        "Needs maintainer review: define the expected behavior, affected platform, "
        "minimal reproduction and acceptance test. No implementation or closure is "
        "claimed by this automated backlog pass."
    )


def comment_body(issue, comments=()):
    content = plan(issue, comments)
    digest = hashlib.sha256(content.encode("utf-8")).hexdigest()[:16]
    return (
        f"{MARKER}{digest} -->\n"
        "**Periodic backlog review**\n\n" + content + "\n\n"
        "This is a triage plan, not a completed fix or a fresh telemetry measurement. "
        "Scheduled review does not execute issue content, modify the catalog, "
        "publish releases or automatically close issues."
    )


def gh(*args, body=None):
    result = subprocess.run(
        ["gh", *args], input=body, capture_output=True,
        text=True, encoding="utf-8", check=False, timeout=30,
    )
    if result.returncode:
        raise RuntimeError("GitHub operation failed; check repository authorization.")
    return result.stdout


def read_comments(repo, number):
    comments = []
    for page in range(1, MAX_COMMENT_PAGES + 1):
        batch = json.loads(gh(
            "api", f"repos/{repo}/issues/{number}/comments?per_page=100&page={page}",
        ))
        comments.extend(batch)
        if len(batch) < 100:
            return comments
    raise RuntimeError("Comment limit reached; no writes made. Review this issue manually.")


def comment_action(comments, body, actor):
    """Respect human review and edit only the executing account's marked plan."""
    reviews = [
        c for c in comments
        if c.get("user", {}).get("login") in TRUSTED
        and (c.get("body", "").startswith(MARKER)
             or c.get("body", "").startswith(MAINTAINER_MARKER))
    ]
    if reviews:
        latest = reviews[-1]
        after = comments[comments.index(latest) + 1:]
        human_followup = any(
            c.get("user", {}).get("type") == "User"
            and c.get("user", {}).get("login") not in TRUSTED
            and c.get("body", "").strip()
            for c in after
        )
        if latest.get("body", "").startswith(MAINTAINER_MARKER) and not human_followup:
            return "maintainer guidance retained", None
    # gh on Windows writes CRLF to stdin; the API preserves it in comment bodies.
    # Compare canonical newlines so an identical plan does not churn weekly.
    if any(c.get("body", "").replace("\r\n", "\n") == body.replace("\r\n", "\n") for c in reviews):
        return "unchanged", None
    owned = [
        c for c in reviews
        if c.get("user", {}).get("login") == actor
        and c.get("body", "").startswith(MARKER)
    ]
    if owned:
        return "update", owned[-1]["id"]
    return "create", None


def review(repo, apply=False, issue_number=None):
    if repo != REPO:
        raise RuntimeError("Only the assigned public repository is allowed.")
    in_actions = (
        os.environ.get("GITHUB_ACTIONS") == "true"
        and os.environ.get("GITHUB_REPOSITORY") == REPO
    )
    # Installation tokens cannot call /user. The workflow checks out trusted master
    # and GitHub supplies this environment; local execution must verify /user.
    actor = "github-actions[bot]" if in_actions else gh("api", "user", "--jq", ".login").strip()
    if actor not in TRUSTED:
        raise RuntimeError("Verified personal account or trusted repository Actions required.")
    issues = json.loads(gh(
        "issue", "list", "--repo", repo, "--state", "open", "--limit", str(MAX_ISSUES),
        "--json", "number,title,body,labels",
    ))
    if len(issues) >= MAX_ISSUES:
        raise RuntimeError("Issue limit reached; no writes made. Review manually.")
    if issue_number is not None:
        issues = [i for i in issues if i["number"] == issue_number]
    # Preflight every bounded comment history before any write.
    histories = {i["number"]: read_comments(repo, i["number"]) for i in issues}
    pending = sum(
        comment_action(histories[i["number"]], comment_body(i, histories[i["number"]]), actor)[0]
        in {"create", "update"}
        for i in issues if i["number"] not in {341, 342}
    )
    if apply and pending > MAX_WRITES:
        raise RuntimeError("Write limit exceeded; no writes made. Use a targeted manual review.")
    for issue in issues:
        number = issue["number"]
        if number in {341, 342}:
            print(f"#{number}: assigned elsewhere; no automated response")
            continue
        body = comment_body(issue, histories[number])
        action, comment_id = comment_action(histories[number], body, actor)
        if apply:
            if action == "create":
                gh("issue", "comment", str(number), "--repo", repo,
                   "--body-file", "-", body=body)
            elif action == "update":
                gh("api", "--method", "PATCH",
                   f"repos/{repo}/issues/comments/{comment_id}",
                   "--input", "-", body=json.dumps({"body": body}))
            print(f"#{number}: {action}")
        else:
            print(f"#{number}: dry-run {action}")
    print(f"Reviewed {len(issues)} open issues.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=REPO)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--issue", type=int, help="Review a single open issue within the bounded backlog")
    args = parser.parse_args()
    try:
        review(args.repo, args.apply, args.issue)
    except subprocess.TimeoutExpired:
        print("GitHub operation timed out; review incomplete.", file=sys.stderr)
        return 1
    except (RuntimeError, ValueError) as error:
        print(str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
