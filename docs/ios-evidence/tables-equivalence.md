# Tables pack equivalence, 2026-12-19

Workflow `tables-equivalence.yml`, run 50473085926 (branch `safe-mode-default-on`), macOS runner, Mojang's real 26.3 jars fetched by `tools/fetch_minecraft_dir.py`.

Result: **success, "prepared folders match"**. A folder prepared with Java (`--prepare --complete`) and a folder assembled from the tables pack with no Java (`assemble`, which also copies the sounds) are identical file by file (SHA-256, `tools/prepare_normalise.txt` hides nothing).

The pack (`tables-26.3-o5`: 47 entries, 126.6 MB unpacked, 4,174,223 bytes zipped) holds only computed tables: no jar, no `assets/`, no `sounds/`, no class file, no language file. The packer refuses any file that equals a jar member. Its file list is printed in the run's "Pack the computed tables" step.

What the 47 entries are, read from the published zip on 2026-12-20: registries and items (`registries.json`, `items.json`, `attributes.json`, `command-registries.json`, `commands.json`), block data (`block-behaviours.json`, `cached-collision.nbt`, `occlusion.nbt`, `worldgen/blocks/*`, `worldgen/block_flags.json`), world generation (`biome-parameters/*`, `worldgen/biome_parameters/*`), entity, damage and mob data (`entity-*.json`, `damage-*.json`, `mob-data.json`, `movement-properties.nbt`), model and render data (`model-states.json`, `render-definitions.json`), data-fixer tables (`datafix-tables.json`), the creative inventory, and facts files (`facts.json`, `gameplay-facts.json`), plus empty export logs and the desktop manifest template.

**Open question for the owner, not decided here.** These tables are computed by running Mojang's code on Mojang's game files, so they are derived from them even though no Mojang file is copied. Whether publishing them counts as distributing Mojang's content is a legal call; the project's earlier rule was to host nothing of Mojang's, and the upstream maintainer flagged the same question (`docs/IOS_FEASIBILITY_REPORT.md`, `docs/IOS_PREPARE_WITHOUT_JIT.md`). Serving the file from the repository instead of a release page does not change the answer: it is still public to anyone with the link.

Not covered: libraries of the republished version JSON (not in the lock), a run on a phone. The pack is committed under `tables/` and pinned in `TablesPackPin.swift` (2026-12-20).
