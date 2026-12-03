# DEV GUIDE — Grave Sovereign

Stub created in Step 01. Later steps add: regenerate/reload workflow for art and data (Step 05), console commands (Step 04), check tools (Step 04).

## Folders
- Project: `D:\Dev\Necro\Necro Project creation space\GraveSovereign` (contains `GraveSovereign.yyp`).
- Prompt pack: `D:\Dev\Necro` (`prompts\`, `design\`, `ROADMAP.md`).

## Python setup (Windows PowerShell 5.1)
1. Install Python 3.11–3.15 from python.org (tick "Add python.exe to PATH"). Check: `python --version`. If that opens the Microsoft Store, Python is not on PATH.
2. Install the two dependencies: `python -m pip install -r tools\requirements.txt` (run in the project folder).
3. If pip starts *compiling* a package (no wheel for your Python), stop: install Python 3.13 alongside and use a venv: `py -3.13 -m venv .venv`, then `.venv\Scripts\python -m pip install -r tools\requirements.txt`.

## Environment check
`python tools\check_env.py` (works from any folder). One PASS/WARN/FAIL line per check, a fix hint per FAIL, last line `ENV OK`; exit code 1 on any failure.

## Running the game
Open `GraveSovereign.yyp` in GameMaker LTS 2026, press F5 (green ▶). Debug text appears in the IDE Output panel.

## Git
- Commit after every finished step (`git add -A`, then `git commit -m "Step NN: ..."`).
- **Commit before any step that touches `.yyp` / `.yy` files**, and close GameMaker while Claude edits them; re-open the project afterwards.
- Remote: `https://github.com/Darkshade303/Grave-Sovereign` (`origin`).
- `tools/out/` is git-ignored (previews and reports). `datafiles/` is committed: generated outputs are the source of truth.
