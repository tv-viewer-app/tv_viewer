#!/usr/bin/env python3
"""
TV Viewer - Cross-platform IPTV Streaming Application

A worldwide TV streams viewer that:
- Discovers and polls open IPTV repositories
- Validates streams in background
- Provides categorized channel browsing
- Plays streams in a separate window with controls
- Caches working channels for faster startup
"""

import sys
import os
import gc
import atexit

# Enable Windows DPI awareness for proper font/UI scaling
if sys.platform == 'win32':
    try:
        import ctypes
        ctypes.windll.shcore.SetProcessDpiAwareness(1)  # Per-monitor DPI aware
    except Exception:
        try:
            ctypes.windll.user32.SetProcessDPIAware()
        except Exception:
            pass

# Optimize Python for better performance
sys.setrecursionlimit(2000)  # Reasonable limit

# Enable garbage collection optimization
gc.set_threshold(700, 10, 10)  # More aggressive GC for lower memory

# Add project root to path for imports
if getattr(sys, 'frozen', False):
    # Running as compiled executable
    BASE_DIR = os.path.dirname(sys.executable)
else:
    # Running as script
    BASE_DIR = os.path.dirname(os.path.abspath(__file__))

sys.path.insert(0, BASE_DIR)
os.chdir(BASE_DIR)  # Set working directory

# Security: Remove CWD from DLL search path to mitigate DLL hijacking (Windows)
if sys.platform == 'win32':
    try:
        import ctypes
        ctypes.windll.kernel32.SetDllDirectoryW("")
    except Exception:
        pass

# Configure VLC for PyInstaller executables (Issue #35)
if getattr(sys, 'frozen', False):
    # Running as PyInstaller executable - ensure VLC can find system libraries
    import ctypes.util
    
    # Add common VLC library paths to LD_LIBRARY_PATH
    vlc_lib_paths = [
        '/usr/lib/x86_64-linux-gnu',
        '/usr/lib64',
        '/usr/lib',
        '/usr/local/lib',
    ]
    
    # Set VLC plugin path to system location
    vlc_plugin_paths = [
        '/usr/lib/x86_64-linux-gnu/vlc/plugins',
        '/usr/lib64/vlc/plugins',
        '/usr/lib/vlc/plugins',
        '/usr/local/lib/vlc/plugins',
    ]
    
    # Find and set VLC_PLUGIN_PATH
    for plugin_path in vlc_plugin_paths:
        if os.path.exists(plugin_path):
            os.environ['VLC_PLUGIN_PATH'] = plugin_path
            print(f"VLC plugin path set to: {plugin_path}")
            break
    
    # Ensure LD_LIBRARY_PATH includes VLC libraries
    ld_path = os.environ.get('LD_LIBRARY_PATH', '')
    for lib_path in vlc_lib_paths:
        if os.path.exists(lib_path) and lib_path not in ld_path:
            if ld_path:
                ld_path = f"{lib_path}:{ld_path}"
            else:
                ld_path = lib_path
    
    if ld_path:
        os.environ['LD_LIBRARY_PATH'] = ld_path
        print(f"LD_LIBRARY_PATH configured for VLC")


# SECURITY: Package names below are hardcoded — NEVER load from external config.
# __import__() is called with these names for dependency checking.
REQUIRED_PACKAGES = {
    'customtkinter': ('customtkinter', '5.2.0'),
    'PIL': ('Pillow', '10.0.0'),
    'aiohttp': ('aiohttp', '3.9.0'),
    'requests': ('requests', '2.31.0'),
}

# Optional packages (app works without them but with reduced functionality)
OPTIONAL_PACKAGES = {
    'vlc': ('python-vlc', '3.0.18122', 'Video playback will not work'),
    'pychromecast': ('pychromecast', '13.0.0', 'Google Cast will not be available'),
    'ttkbootstrap': ('ttkbootstrap', '1.10.0', 'Enhanced UI styling not available'),
}


def check_vlc():
    """Return actionable guidance if VLC's Python binding or native runtime fails."""
    try:
        __import__('vlc')
    except ImportError:
        return (
            "python-vlc: Video playback will not work. "
            "Install the Python binding with: pip install python-vlc. "
            "Also ensure VLC media player is installed on your system."
        )
    except OSError:
        # python-vlc loads native libraries at import time (#341). Do not
        # echo loader details, which can contain private filesystem paths.
        guidance = (
            "python-vlc: Video playback will not work. "
            "The native VLC libraries could not be loaded. "
            "Install or repair VLC media player for your system and Python architecture"
        )
        if sys.platform == 'darwin':
            guidance += " and place VLC.app in /Applications"
        return guidance + ", then restart TV Viewer. Reinstalling python-vlc alone is not enough."
    return None


def check_requirements():
    """Check if all required packages are installed.
    
    Returns:
        tuple: (success: bool, missing: list, warnings: list)
    """
    missing = []
    warnings = []
    
    # Check required packages
    for import_name, (package_name, min_version) in REQUIRED_PACKAGES.items():
        try:
            module = __import__(import_name)
            # Try to get version and enforce minimum
            version = getattr(module, '__version__', None) or getattr(module, 'VERSION', None)
            if version and version != 'unknown':
                try:
                    from packaging.version import Version
                    if Version(str(version)) < Version(min_version):
                        warnings.append(
                            f"{package_name} {version} is below minimum {min_version} — please upgrade"
                        )
                except Exception:
                    # packaging not available — fall back to simple tuple comparison
                    try:
                        cur = tuple(int(x) for x in str(version).split('.')[:3])
                        req = tuple(int(x) for x in min_version.split('.')[:3])
                        if cur < req:
                            warnings.append(
                                f"{package_name} {version} is below minimum {min_version} — please upgrade"
                            )
                    except (ValueError, TypeError):
                        pass  # unparseable version — skip check
        except ImportError:
            missing.append(f"{package_name}>={min_version}")
    
    # Check optional packages
    for import_name, (package_name, min_version, warning_msg) in OPTIONAL_PACKAGES.items():
        if import_name == 'vlc':
            vlc_warning = check_vlc()
            if vlc_warning:
                warnings.append(vlc_warning)
            continue
        try:
            __import__(import_name)
        except ImportError:
            warnings.append(f"{package_name}: {warning_msg}")
    
    return len(missing) == 0, missing, warnings


def show_requirements_error(missing: list):
    """Show error dialog for missing requirements."""
    msg = "Missing required packages:\n\n"
    msg += "\n".join(f"  • {pkg}" for pkg in missing)
    msg += "\n\nInstall with:\n"
    msg += f"  pip install {' '.join(missing)}"
    
    # Try to show GUI error if tkinter available
    try:
        import tkinter as tk
        from tkinter import messagebox
        root = tk.Tk()
        root.withdraw()
        messagebox.showerror("TV Viewer - Missing Dependencies", msg)
        root.destroy()
    except Exception:
        pass
    
    print("\n" + "="*50)
    print("ERROR: Missing required dependencies")
    print("="*50)
    print(msg)
    print("="*50 + "\n")


def cleanup_temp_files():
    """Clean up temporary files and force garbage collection."""
    # Force garbage collection
    gc.collect()
    print("Cleanup complete")


def main():
    """Application entry point."""
    import config
    print("Starting TV Viewer...")

    # ---- File logging (Issue #176): persist all logs + uncaught exceptions
    # to ``~/.tv_viewer/app.log`` so post-crash diagnostics is possible
    # even when SUPABASE telemetry is disabled. -------------------------
    try:
        import logging
        from logging.handlers import RotatingFileHandler
        log_dir = os.path.join(os.path.expanduser("~"), ".tv_viewer")
        os.makedirs(log_dir, exist_ok=True)
        log_path = os.path.join(log_dir, "app.log")
        handler = RotatingFileHandler(
            log_path, maxBytes=2_000_000, backupCount=3, encoding="utf-8"
        )
        handler.setFormatter(logging.Formatter(
            "%(asctime)s [%(levelname)s] %(name)s: %(message)s"
        ))
        root_logger = logging.getLogger()
        root_logger.setLevel(logging.INFO)
        # Avoid duplicate handlers on hot-reload
        if not any(isinstance(h, RotatingFileHandler) for h in root_logger.handlers):
            root_logger.addHandler(handler)
        # Capture uncaught exceptions in the log file too
        _prev_hook = sys.excepthook
        def _log_excepthook(exc_type, exc_value, exc_tb):
            try:
                logging.getLogger("crash").critical(
                    "Uncaught exception", exc_info=(exc_type, exc_value, exc_tb)
                )
            finally:
                _prev_hook(exc_type, exc_value, exc_tb)
        sys.excepthook = _log_excepthook
        print(f"File logging enabled: {log_path}")
    except Exception as e:
        print(f"Warning: Could not enable file logging: {e}")

    # Install crash reporter early
    try:
        from utils.crash_reporter import install_global_handler
        install_global_handler()
        print("Crash reporter installed")
    except Exception as e:
        print(f"Warning: Could not install crash reporter: {e}")

    # Catch crashes that happen in background daemon threads (e.g. the
    # StreamChecker asyncio thread). Without this hook those exceptions
    # are silently lost; with it they are silently telemetered to Supabase
    # so we can improve the client. No user-facing dialog — bg threads
    # often crash in startup/idle and a dialog would be jarring.
    try:
        import threading
        def _bg_thread_excepthook(args):
            exc_type, exc_value, exc_tb, thread = (
                args.exc_type, args.exc_value, args.exc_traceback, args.thread,
            )
            if issubclass(exc_type, (KeyboardInterrupt, SystemExit)):
                return
            try:
                logging.getLogger("crash").error(
                    "Unhandled exception in thread %r",
                    getattr(thread, "name", "?"),
                    exc_info=(exc_type, exc_value, exc_tb),
                )
            except Exception:
                pass
            try:
                from utils.analytics import analytics
                import asyncio as _a
                loop = _a.new_event_loop()
                try:
                    loop.run_until_complete(
                        analytics.track_error(
                            exc_value,
                            context=f"thread:{getattr(thread, 'name', '?')[:32]}",
                            severity="error",
                            is_handled=False,
                            tb=exc_tb,
                        )
                    )
                finally:
                    loop.close()
            except Exception:
                pass
        if hasattr(threading, "excepthook"):
            threading.excepthook = _bg_thread_excepthook
    except Exception as e:
        print(f"Warning: Could not install thread crash hook: {e}")
    
    # Initialize anonymous analytics in a background daemon thread so the
    # UI can render without waiting on network/disk I/O (Issue #163).
    def _init_analytics_async():
        try:
            import asyncio
            from utils.analytics import analytics
            loop = asyncio.new_event_loop()
            try:
                loop.run_until_complete(analytics.initialize())
                loop.run_until_complete(analytics.track_app_launch())
            finally:
                loop.close()
            print("Analytics initialized")
        except Exception as e:
            print(f"Warning: Analytics init skipped: {e}")

    try:
        import threading
        threading.Thread(target=_init_analytics_async, daemon=True).start()
    except Exception as e:
        print(f"Warning: Analytics thread failed to start: {e}")
    
    # Check requirements first
    success, missing, warnings = check_requirements()
    
    if not success:
        show_requirements_error(missing)
        sys.exit(1)
    
    # Show warnings for optional packages
    for warning in warnings:
        print(f"Warning: {warning}")

    if not any(warning.startswith("python-vlc:") for warning in warnings):
        print("VLC library found")
    
    # Register cleanup on exit (flush analytics before exit)
    def _cleanup():
        try:
            import asyncio
            from utils.analytics import analytics
            # Create a fresh event loop for shutdown — the main loop may already
            # be closed by the time atexit handlers fire.
            loop = asyncio.new_event_loop()
            try:
                loop.run_until_complete(analytics.flush())
            finally:
                loop.close()
        except Exception:
            pass
        cleanup_temp_files()
    
    atexit.register(_cleanup)
    
    # ── First-run consent dialog (Feature #140) ──────────────────────
    # Show before MainWindow creation so the user can decline and exit.
    if not getattr(config, 'CONSENT_ACCEPTED', False):
        _consent_root = None
        try:
            # Use plain tk.Tk() for consent — CTk's singleton conflicts with Toplevel children
            import tkinter as _tk
            _consent_root = _tk.Tk()
            _consent_root.withdraw()
            # Enable DPI awareness for the consent dialog on Windows
            try:
                import ctypes as _ctypes
                _ctypes.windll.shcore.SetProcessDpiAwareness(1)
            except Exception:
                pass
            from ui.consent_dialog import show_consent_dialog
            consent_result = show_consent_dialog(_consent_root)
            if not consent_result.get('accepted', False):
                print("User declined consent. Exiting.")
                sys.exit(0)
            # Persist consent
            config.CONSENT_ACCEPTED = True
            config.TELEMETRY_ENABLED = consent_result.get('analytics', False)
            # Save consent state to channels_config.json
            import json as _json
            _cfg_path = config.CHANNELS_CONFIG_FILE
            _cfg_data = {}
            try:
                if os.path.exists(_cfg_path):
                    with open(_cfg_path, 'r', encoding='utf-8') as _f:
                        _cfg_data = _json.load(_f)
            except Exception:
                pass
            _cfg_data['consent_accepted'] = True
            _cfg_data['analytics_enabled'] = consent_result.get('analytics', False)
            try:
                with open(_cfg_path, 'w', encoding='utf-8') as _f:
                    _json.dump(_cfg_data, _f, indent=2, ensure_ascii=False)
            except Exception:
                pass
        except SystemExit:
            raise
        except Exception as e:
            print(f"Warning: Consent dialog failed: {e}")
            # Allow app to continue if dialog fails
        finally:
            if _consent_root is not None:
                try:
                    _consent_root.destroy()
                except Exception:
                    pass

    # Import after path setup and requirements check
    # TV Mode is now the primary UI (refactored from MainWindow)
    try:
        from ui.tv_mode import TVModeApp
        
        # Create and run the TV mode app
        app = TVModeApp()
        app.run()
    except Exception as e:
        import traceback
        error_msg = f"Fatal error: {e}\n\n{traceback.format_exc()}"
        print(error_msg, file=sys.stderr)
        # Show GUI error dialog if possible
        try:
            import tkinter as tk
            from tkinter import messagebox
            root = tk.Tk()
            root.withdraw()
            messagebox.showerror(
                "TV Viewer - Fatal Error",
                f"The application encountered a fatal error and must close.\n\n{e}\n\n"
                "Check the log file for details."
            )
            root.destroy()
        except Exception:
            pass
        sys.exit(1)
    
    # Explicit cleanup after mainloop exits
    _cleanup()


if __name__ == "__main__":
    main()
