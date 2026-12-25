"""Desktop preflight regressions for native VLC import failures (issue #341)."""

import builtins
import sys
from types import ModuleType, SimpleNamespace
from unittest.mock import AsyncMock, Mock

import pytest

import main


@pytest.fixture
def dependency_import(monkeypatch):
    """Isolate dependency checks from installed packages and native libraries."""
    real_import = builtins.__import__
    failures = {}
    calls = []
    dependencies = {**main.REQUIRED_PACKAGES, **main.OPTIONAL_PACKAGES}

    def fake_import(name, *args, **kwargs):
        if name in dependencies:
            calls.append(name)
            if name in failures:
                raise failures[name]
            return SimpleNamespace(__version__="99.0.0")
        return real_import(name, *args, **kwargs)

    monkeypatch.setattr(builtins, "__import__", fake_import)
    return failures, calls


def test_macos_missing_native_core_is_an_optional_warning(monkeypatch, dependency_import):
    failures, _ = dependency_import
    failures["vlc"] = OSError("dlopen(libvlccore.dylib): private-loader-detail")
    monkeypatch.setattr(sys, "platform", "darwin")

    success, missing, warnings = main.check_requirements()

    assert success is True
    assert missing == []
    assert len(warnings) == 1
    assert "native VLC libraries could not be loaded" in warnings[0]
    assert "Install or repair VLC media player" in warnings[0]
    assert "Python architecture" in warnings[0]
    assert "VLC.app in /Applications" in warnings[0]
    assert "restart TV Viewer" in warnings[0]
    assert "Reinstalling python-vlc alone is not enough" in warnings[0]
    assert "private-loader-detail" not in warnings[0]


def test_missing_python_binding_has_pip_guidance(dependency_import):
    failures, _ = dependency_import
    failures["vlc"] = ModuleNotFoundError("No module named 'vlc'")

    success, missing, warnings = main.check_requirements()

    assert success is True
    assert missing == []
    assert len(warnings) == 1
    assert "pip install python-vlc" in warnings[0]
    assert "VLC media player" in warnings[0]
    assert "native VLC libraries could not be loaded" not in warnings[0]


def test_healthy_dependencies_are_unchanged(dependency_import):
    _, calls = dependency_import

    assert main.check_requirements() == (True, [], [])
    assert calls.count("vlc") == 1


def test_required_and_other_optional_import_failures_are_unchanged(dependency_import):
    failures, _ = dependency_import
    failures["customtkinter"] = ImportError("missing")
    failures["pychromecast"] = ImportError("missing")

    success, missing, warnings = main.check_requirements()

    assert success is False
    assert missing == ["customtkinter>=5.2.0"]
    assert warnings == ["pychromecast: Google Cast will not be available"]


@pytest.mark.parametrize("platform", ["win32", "linux"])
def test_native_failure_guidance_is_platform_specific(monkeypatch, dependency_import, platform):
    failures, _ = dependency_import
    failures["vlc"] = OSError("native library unavailable")
    monkeypatch.setattr(sys, "platform", platform)

    success, missing, warnings = main.check_requirements()

    assert success is True
    assert missing == []
    assert "Install or repair VLC media player" in warnings[0]
    assert "/Applications" not in warnings[0]


def test_unrelated_optional_oserror_is_not_suppressed(dependency_import):
    failures, _ = dependency_import
    failures["pychromecast"] = OSError("unrelated failure")

    with pytest.raises(OSError, match="unrelated failure"):
        main.check_requirements()


@pytest.mark.parametrize("failure", [None, ImportError("missing"), OSError("libvlccore.dylib")])
def test_main_reaches_ui_without_reimporting_vlc(
    monkeypatch, dependency_import, capsys, failure
):
    failures, calls = dependency_import
    if failure is not None:
        failures["vlc"] = failure
    monkeypatch.setattr(sys, "platform", "darwin")

    # No GUI, filesystem writes, network, telemetry or background threads.
    monkeypatch.setitem(sys.modules, "config", SimpleNamespace(CONSENT_ACCEPTED=True))
    reporter = ModuleType("utils.crash_reporter")
    reporter.install_global_handler = Mock()
    monkeypatch.setitem(sys.modules, "utils.crash_reporter", reporter)
    analytics_module = ModuleType("utils.analytics")
    analytics_module.analytics = SimpleNamespace(flush=AsyncMock())
    monkeypatch.setitem(sys.modules, "utils.analytics", analytics_module)
    tv_mode = ModuleType("ui.tv_mode")
    tv_mode.TVModeApp = Mock()
    monkeypatch.setitem(sys.modules, "ui.tv_mode", tv_mode)
    monkeypatch.setattr(main.os, "makedirs", Mock())
    monkeypatch.setattr("logging.handlers.RotatingFileHandler", Mock(side_effect=OSError("disabled")))
    monkeypatch.setattr("threading.Thread", Mock())
    monkeypatch.setattr("threading.excepthook", None)
    monkeypatch.setattr(main.atexit, "register", Mock())
    monkeypatch.setattr(main, "cleanup_temp_files", Mock())

    main.main()

    tv_mode.TVModeApp.assert_called_once_with()
    tv_mode.TVModeApp.return_value.run.assert_called_once_with()
    assert calls.count("vlc") == 1
    output = capsys.readouterr().out
    if failure is None:
        assert "VLC library found" in output
        assert "Warning: python-vlc:" not in output
    else:
        assert "Warning: python-vlc:" in output
        assert "VLC library found" not in output
