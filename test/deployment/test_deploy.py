"""Guard the single-database deployment constraints without calling Bunny."""
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import MagicMock, patch
import urllib.error

spec = importlib.util.spec_from_file_location("deploy", Path(__file__).resolve().parents[2] / "scripts/deploy-bunny.py")
deploy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(deploy)


class DeploymentGuardsTest(unittest.TestCase):
    def test_two_ready_pods_fail_even_when_bunny_reports_active(self):
        overview = {"status": "active", "regions": [{"pods": [
            {"name": "one", "status": "ready"}, {"name": "two", "status": "ready"},
        ]}]}
        with self.assertRaisesRegex(RuntimeError, "More than one ready pod"):
            deploy.ready_pod(overview)

    def test_rollout_is_not_finished_while_old_pod_is_deleting(self):
        overview = {"status": "active", "regions": [{"pods": [
            {"name": "old", "status": "deleting"}, {"name": "new", "status": "ready"},
        ]}]}
        self.assertIsNone(deploy.ready_pod(overview))

    def test_replacement_volume_requires_manual_recovery(self):
        volumes = {"items": [{"name": "data", "volumeInstances": [{"id": "empty-replacement"}]}]}
        with self.assertRaisesRegex(RuntimeError, "Provisioned volume was replaced"):
            deploy.volume_identity(volumes, {"volume": "data", "volume_instance_id": "original"})

    def test_second_volume_is_not_silently_selected(self):
        volumes = {"items": [{"name": "data", "volumeInstances": [{"id": "old"}, {"id": "new"}]}]}
        with self.assertRaisesRegex(RuntimeError, "exactly one persistent volume"):
            deploy.volume_identity(volumes, {"volume": "data", "region": "DE"})

    def test_volume_size_must_match_the_recorded_size(self):
        volumes = {"items": [{"name": "data", "size": 4, "volumeInstances": [{
            "id": "original", "region": "DE", "status": "attached",
            "attachedPods": ["one"], "size": 3,
        }]}]}
        with self.assertRaisesRegex(RuntimeError, "volume size"):
            deploy.volume_identity(volumes, {"volume": "data", "region": "DE",
                                            "volume_instance_id": "original", "volume_size_gb": 4})


class RolloutStatusTest(unittest.TestCase):
    CONFIG = {"app_id": "app", "image_tag": "latest", "environment": {}, "url": "https://demo.test"}

    def roll_out(self, statuses):
        """Deploy a new image while Bunny reports the given statuses, one per poll."""
        def overview(status, pod):
            return {"status": status, "regions": [{"pods": [{"name": pod, "status": "ready"}]}]}

        # The last status repeats, so a stuck app stays stuck.
        polls = iter([overview("active", "old")] + [
            overview(status, "new" if status == "active" else "old") for status in statuses])
        last = overview(statuses[-1], "old")
        container = {"id": "container", "imageRegistryId": "registry", "imageDigest": "new-digest",
                     "environmentVariables": [{"name": "SECRET_KEY_BASE", "value": "test"}],
                     "entryPoint": {}}

        def api(method, path, body=None):
            if path.endswith("/overview"):
                return next(polls, last)
            return {"digest": "new-digest"} if path.endswith("/digest") else {}

        clock = [0.0]

        def sleep(seconds):
            clock[0] += seconds

        with patch.object(deploy, "api", side_effect=api), \
                patch.object(deploy, "validate_app", return_value=container), \
                patch.object(deploy, "volume_identity", return_value="volume"), \
                patch.object(deploy, "check_http") as check_http, \
                patch.object(deploy.time, "monotonic", side_effect=lambda: clock[0]), \
                patch.object(deploy.time, "sleep", side_effect=sleep):
            try:
                deploy.deploy(self.CONFIG)
                check_http.assert_called_once()
            finally:
                self.elapsed = clock[0]

    def test_brief_inactive_status_does_not_fail_the_rollout(self):
        self.roll_out(["inactive", "progressing", "active"])

    def test_separate_inactive_moments_do_not_add_up(self):
        self.roll_out((["inactive"] * 8 + ["progressing"]) * 2 + ["active"])

    def test_app_that_stays_inactive_fails_after_the_grace_period(self):
        with self.assertRaisesRegex(RuntimeError, "App stopped"):
            self.roll_out(["inactive"])
        self.assertEqual(self.elapsed, 60)

    def test_suspended_app_fails_at_once(self):
        with self.assertRaisesRegex(RuntimeError, "App stopped"):
            self.roll_out(["suspended"])
        self.assertEqual(self.elapsed, 0)


class HttpReadinessTest(unittest.TestCase):
    def test_temporary_cdn_503_does_not_fail_a_healthy_rollout(self):
        response = MagicMock()
        response.__enter__.return_value = response
        response.status = 200
        response.headers = {"Content-Type": "text/html"}
        response.read.return_value = b"Texttile"
        unavailable = urllib.error.HTTPError("https://demo.test/blog", 503, "Unavailable", {}, None)
        self.addCleanup(unavailable.close)
        with patch.object(deploy.urllib.request, "urlopen", side_effect=[unavailable, response, response]), patch.object(deploy.time, "sleep") as sleep:
            deploy.check_http({"url": "https://demo.test"})
            sleep.assert_called_once()

    def test_permanent_http_failure_is_not_retried(self):
        missing = urllib.error.HTTPError("https://demo.test/blog", 404, "Not found", {}, None)
        self.addCleanup(missing.close)
        with patch.object(deploy.urllib.request, "urlopen", side_effect=missing), patch.object(deploy.time, "sleep") as sleep:
            with self.assertRaises(urllib.error.HTTPError):
                deploy.check_http({"url": "https://demo.test"})
            sleep.assert_not_called()


class EnvironmentMergeTest(unittest.TestCase):
    def test_lettermint_secrets_override_existing_mail_config_and_drop_resend_key(self):
        existing = {
            "SECRET_KEY_BASE": "keep",
            "MAIL_ADAPTER": "resend",
            "MAIL_FROM": "blog@staging.texttile.blog",
            "RESEND_API_KEY": "re_old",
        }
        secrets = {
            "MAIL_ADAPTER": "lettermint",
            "MAIL_FROM": "blog@texttile.blog",
            "LETTERMINT_API_TOKEN": "lm_new",
        }
        merged = deploy.merge_environment(existing, {"PORT": "4000"}, secrets)
        self.assertEqual(merged["SECRET_KEY_BASE"], "keep")
        self.assertEqual(merged["MAIL_ADAPTER"], "lettermint")
        self.assertEqual(merged["MAIL_FROM"], "blog@texttile.blog")
        self.assertEqual(merged["LETTERMINT_API_TOKEN"], "lm_new")
        self.assertNotIn("RESEND_API_KEY", merged)

    def test_missing_mail_secrets_preserve_existing_values(self):
        existing = {
            "SECRET_KEY_BASE": "keep",
            "MAIL_ADAPTER": "lettermint",
            "MAIL_FROM": "blog@texttile.blog",
            "LETTERMINT_API_TOKEN": "lm_existing",
        }
        merged = deploy.merge_environment(existing, {"PORT": "4000"}, {})
        self.assertEqual(merged["MAIL_ADAPTER"], "lettermint")
        self.assertEqual(merged["MAIL_FROM"], "blog@texttile.blog")
        self.assertEqual(merged["LETTERMINT_API_TOKEN"], "lm_existing")

    def test_github_secrets_replace_the_signing_key_and_accounts(self):
        existing = {"SECRET_KEY_BASE": "old-key", "ADMIN_USERS": "one@example.org,two@example.org"}
        secrets = {"SECRET_KEY_BASE": "new-key", "ADMIN_USERS": "one@example.org"}
        self.assertEqual(deploy.merge_environment(existing, {}, secrets), secrets)

    def test_unlisted_host_variables_are_dropped_and_accounts_are_kept(self):
        existing = {
            "SECRET_KEY_BASE": "keep",
            "ADMIN_USERS": "one@example.org",
            "PORT": "4000",
            "ERL_FLAGS": "+S 2:2",
            "MALLOC_ARENA_MAX": "2",
        }
        merged = deploy.merge_environment(existing, {"PORT": "4000"}, {})
        self.assertEqual(merged, {
            "SECRET_KEY_BASE": "keep", "ADMIN_USERS": "one@example.org", "PORT": "4000",
        })


if __name__ == "__main__":
    unittest.main()
