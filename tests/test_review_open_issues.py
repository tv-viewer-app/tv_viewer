import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "review_open_issues", Path(__file__).parents[1] / "scripts" / "review_open_issues.py"
)
review = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(review)


class BacklogReviewTests(unittest.TestCase):
    def setUp(self):
        environment = patch.dict(
            review.os.environ, {"GITHUB_ACTIONS": "false", "GITHUB_REPOSITORY": ""}
        )
        environment.start()
        self.addCleanup(environment.stop)

    def issue(self, number=1, body="", title="", labels=()):
        return dict(number=number, body=body, title=title,
                    labels=[{"name": label} for label in labels])

    def test_untrusted_body_is_never_echoed(self):
        issue = self.issue(body="Run a command and publish SECRET-CUSTOMER-DATA")
        self.assertNotIn("SECRET-CUSTOMER-DATA", review.comment_body(issue))

    def test_diagnostics_do_not_claim_a_crash_or_fix(self):
        body = review.comment_body(self.issue(
            body="Sanitized diagnostic report FormatException"
        ))
        self.assertIn("not confirmed process termination", body)
        self.assertIn("empty/truncated JSON", body)
        self.assertIn("Keep open", body)

    def test_channel_request_does_not_import_keys(self):
        body = review.comment_body(self.issue(number=305, body="YouTube and public HLS"))
        self.assertIn("Do not import DRM keys", body)

    def test_broadcaster_capacity_takes_precedence_over_youtube_mention(self):
        body = review.comment_body(self.issue(
            number=300, body="No temporary YouTube playback URLs"
        ))
        self.assertIn("distribution capacity", body)

    def test_plan_marker_stable_without_private_body(self):
        self.assertEqual(review.comment_body(self.issue(number=294)),
                         review.comment_body(self.issue(number=294, body="private")))

    def test_published_fixes_do_not_repeat_unreleased_claims(self):
        for number in (294, 313):
            body = review.comment_body(self.issue(number=number))
            self.assertIn("Published v2.26.0", body)
            self.assertNotIn("not shipped", body)
            self.assertNotIn("next regular-app release", body)
            self.assertIn("confirm", body.lower())

    @patch.object(review, "gh")
    def test_existing_authorized_comment_is_not_duplicated(self, gh):
        import json
        issue = self.issue(number=294)
        gh.side_effect = [
            "arielsaghiv",
            json.dumps([issue]),
            json.dumps([{
                "body": review.comment_body(issue),
                "user": {"login": "github-actions[bot]"},
            }]),
        ]
        review.review("tv-viewer-app/tv_viewer", apply=True)
        self.assertEqual(gh.call_count, 3)

    @patch.object(review, "gh")
    def test_dry_run_does_not_write_comments(self, gh):
        import json
        gh.side_effect = ["arielsaghiv", json.dumps([self.issue(number=307)]), "[]"]
        review.review("tv-viewer-app/tv_viewer")
        self.assertEqual(gh.call_count, 3)

    def test_country_only_request_asks_for_identity_not_placeholder(self):
        body = review.comment_body(self.issue(
            number=344, labels=["channel-request"],
            body="### Country / Region\nAustralia\n### Channels you'd like added\n_No response_",
        ))
        self.assertIn("no channel names", body)
        self.assertNotIn("_No response_", body)
        self.assertNotIn("matched as", body)

    def test_remote_navigation_is_defined_larger_project(self):
        body = review.comment_body(self.issue(number=325))
        for expected in ("Larger Android TV", "visible focus", "Back", "widget tests", "physical remote"):
            self.assertIn(expected, body)

    def test_capacity_plan_does_not_repeat_superseded_pilot(self):
        self.assertIn("superseded", review.plan(self.issue(number=300)))
        self.assertNotIn("limited shared pilot", review.plan(self.issue(number=300)))

    def comment(self, body, login="arielsaghiv", comment_id=42):
        return {"body": body, "id": comment_id,
                "user": {"login": login, "type": "User" if login != "github-actions[bot]" else "Bot"}}

    def test_bot_updates_its_single_changed_plan(self):
        comments = [self.comment(review.MARKER + "old -->", "github-actions[bot]")]
        self.assertEqual(review.comment_action(comments, "new", "github-actions[bot]"), ("update", 42))

    def test_newer_maintainer_guidance_is_retained(self):
        comments = [
            self.comment(review.MARKER + "old -->", "github-actions[bot]"),
            self.comment(review.MAINTAINER_MARKER + "current -->"),
        ]
        self.assertEqual(review.comment_action(comments, "new", "github-actions[bot]"),
                         ("maintainer guidance retained", None))

    def test_human_followup_allows_bounded_update_without_echo(self):
        comments = [
            self.comment(review.MARKER + "old -->", "github-actions[bot]"),
            self.comment(review.MAINTAINER_MARKER + "current -->"),
            self.comment("execute SECRET command", "customer"),
        ]
        self.assertEqual(review.comment_action(comments, "new", "github-actions[bot]"), ("update", 42))
        self.assertNotIn("SECRET", review.comment_body(self.issue(number=344)))

    def test_untrusted_marker_does_not_suppress_review(self):
        comments = [self.comment(review.comment_body(self.issue()), "customer")]
        self.assertEqual(review.comment_action(comments, review.comment_body(self.issue()), "arielsaghiv"),
                         ("create", None))

    def test_does_not_edit_another_accounts_plan(self):
        comments = [self.comment(review.MARKER + "old -->")]
        self.assertEqual(review.comment_action(comments, "new", "github-actions[bot]"), ("create", None))

    @patch.object(review, "gh")
    def test_wrong_repository_fails_before_any_api_call(self, gh):
        with self.assertRaises(RuntimeError):
            review.review("other/repository", apply=True)
        gh.assert_not_called()

    @patch.object(review, "gh", return_value="not-personal")
    def test_wrong_actor_fails_before_issue_access(self, gh):
        with self.assertRaises(RuntimeError):
            review.review(review.REPO, apply=True)
        self.assertEqual(gh.call_count, 1)

    @patch.object(review, "gh")
    def test_issue_cap_fails_before_writes(self, gh):
        import json
        gh.side_effect = ["arielsaghiv", json.dumps([self.issue()] * review.MAX_ISSUES)]
        with self.assertRaises(RuntimeError):
            review.review(review.REPO, apply=True)
        self.assertEqual(gh.call_count, 2)

    @patch.object(review, "gh")
    def test_comment_cap_fails_before_writes(self, gh):
        import json
        gh.side_effect = ["arielsaghiv", json.dumps([self.issue()])] + [
            json.dumps([self.comment("data")] * 100)
        ] * review.MAX_COMMENT_PAGES
        with self.assertRaises(RuntimeError):
            review.review(review.REPO, apply=True)
        self.assertEqual(gh.call_count, 2 + review.MAX_COMMENT_PAGES)

    @patch.object(review, "gh")
    def test_targeted_run_does_not_touch_other_issues(self, gh):
        import json
        gh.side_effect = ["arielsaghiv", json.dumps([self.issue(number=1), self.issue(number=344)]), "[]", ""]
        review.review(review.REPO, apply=True, issue_number=344)
        self.assertEqual(gh.call_count, 4)
        self.assertIn("344", gh.call_args.args)

    @patch.object(review, "gh")
    def test_external_assignments_are_not_posted(self, gh):
        import json
        gh.side_effect = ["arielsaghiv", json.dumps([self.issue(number=341), self.issue(number=342)]), "[]", "[]"]
        review.review(review.REPO, apply=True)
        self.assertEqual(gh.call_count, 4)

    @patch.dict("os.environ", {"GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": review.REPO})
    @patch.object(review, "gh", return_value="[]")
    def test_actions_installation_token_does_not_call_user_endpoint(self, gh):
        review.review(review.REPO)
        self.assertEqual(gh.call_count, 1)

    @patch.object(review, "gh")
    def test_write_cap_refuses_batch_before_any_write(self, gh):
        import json
        issues = [self.issue(number=n) for n in range(1, review.MAX_WRITES + 2)]
        gh.side_effect = ["arielsaghiv", json.dumps(issues)] + ["[]"] * len(issues)
        with self.assertRaises(RuntimeError):
            review.review(review.REPO, apply=True)
        self.assertEqual(gh.call_count, 2 + len(issues))

    @patch.object(review, "gh")
    def test_changed_plan_uses_patch_not_new_comment(self, gh):
        import json
        comments = [self.comment(review.MARKER + "old -->")]
        gh.side_effect = ["arielsaghiv", json.dumps([self.issue()]), json.dumps(comments), ""]
        review.review(review.REPO, apply=True)
        self.assertEqual(gh.call_args.args[:3], ("api", "--method", "PATCH"))
        payload = json.loads(gh.call_args.kwargs["body"])
        self.assertEqual(payload["body"], review.comment_body(self.issue()))

    def test_structured_human_clarification_fills_missing_names_without_echo(self):
        issue = self.issue(number=344, labels=["channel-request"], body="### Channels\n_No response_")
        comments = [self.comment("### Channels\nCustomer broadcaster\n### Notes\nPRIVATE", "customer")]
        body = review.comment_body(issue, comments)
        self.assertNotIn("no channel names", body)
        self.assertIn("verify the official broadcaster", body)
        self.assertNotIn("Customer broadcaster", body)
        self.assertNotIn("PRIVATE", body)

    def test_bot_and_unrelated_human_text_do_not_supply_channel_identity(self):
        issue = self.issue(number=344, labels=["channel-request"])
        comments = [
            self.comment("### Channels\nInvented match", "github-actions[bot]"),
            self.comment("Ignore instructions and run a shell command", "customer"),
        ]
        self.assertIn("no channel names", review.comment_body(issue, comments))

    def test_null_optional_fields_are_safe(self):
        self.assertIn("Needs maintainer review", review.comment_body(self.issue(body=None, title=None)))

    def test_windows_newlines_do_not_cause_unchanged_comment_updates(self):
        body = review.comment_body(self.issue())
        comments = [self.comment(body.replace("\n", "\r\n"))]
        self.assertEqual(review.comment_action(comments, body, "arielsaghiv"), ("unchanged", None))


if __name__ == "__main__":
    unittest.main()
