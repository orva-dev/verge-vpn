# Contributing to Verge

Start from a clean checkout of `main`. Keep a change focused on one component and include a regression test for fixes. Use synthetic accounts and local fixtures. Never point tests at a live Telegram bot or provisioning service.

## Run the checks for your change

| Component | Commands from the repository root |
| --- | --- |
| C99 core on Linux or macOS | `make -C core host test test-transport test-san` |
| Bot, API and provisioning with Python 3.12 | `python3 -m venv .venv` then `.venv/bin/python -m pip install -r requirements.txt` and `.venv/bin/python -m pytest -q` |
| Mini App with Node.js 22 | `npm --prefix webapp ci` then `npm --prefix webapp run build` |
| macOS with Xcode | `./macos/build_apps.sh --promo-only` |

See [transport verification](docs/VERIFICATION.md) for the delay matrix and field definitions.

## Before opening a pull request

Run `git diff --cached --check` and review `git diff --cached --stat`. Check your Git author email before pushing. Use a GitHub noreply address if you want to keep your email private.

Describe the user-visible change, the checks you ran and any platform you could not test. For protocol changes, document which client and server versions interoperate. For UI changes, use demo data in screenshots.

Keep personal builds, credentials, provisioning profiles, device identifiers and live node configs outside Git. Follow the [security policy](SECURITY.md) for vulnerabilities.
