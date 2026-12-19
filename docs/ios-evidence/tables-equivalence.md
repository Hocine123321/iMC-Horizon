# Tables pack equivalence, 2026-12-19

Workflow `tables-equivalence.yml`, run 50473085926 (branch `safe-mode-default-on`), macOS runner, Mojang's real 26.3 jars fetched by `tools/fetch_minecraft_dir.py`.

Result: **success, "prepared folders match"**. A folder prepared with Java (`--prepare --complete`) and a folder assembled from the tables pack with no Java (`assemble`, which also copies the sounds) are identical file by file (SHA-256, `tools/prepare_normalise.txt` hides nothing).

The pack (46 files, about 4 MB) holds only computed tables: no jar, no `assets/`, no `sounds/`. Its file list is printed in the run's "Pack the computed tables" step.

Not covered: libraries of the republished version JSON (not in the lock), a run on a phone, the pinned pack release (`TablesPackPin.swift` still holds zeros).
