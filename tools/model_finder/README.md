# The weekly local model check

Council's local models are listed in `models/catalogue.json`. The apps read it
from `main` (through `https://www.spencersmith.site/council/models.json`),
cache it, and check it at most once a day. A model listed with `replaces`
takes the place of the older one: it is offered instead, and readers who use
the older one get the new one downloaded in the background, checked that it
answers, then switched to (when "Keep the model up to date" is on, on Wi-Fi,
with room on the device).

This folder is the job that keeps that list current, so nobody has to watch
Hugging Face by hand. Every Monday `.github/workflows/model-finder.yml`:

1. **Finds** (`finder.py discover`): recent models from the makers in
   `config.json`, under an open licence, ungated, at most 10B parameters, with
   a 4-bit MLX build from mlx-community whose architecture the Apple app can
   load. The build is pinned to today's commit, with every file's size and
   SHA-256, exactly as the built-in list is.
2. **Tests** (`eval_mlx.py`, on an Apple silicon runner): each candidate and
   the model it would replace answer the same 13 questions with the same
   sources and system prompt the app sends (`eval_set.json`, built from the
   KJV and other texts in Council's library by `build_eval_set.py`). Each answer is
   checked for the facts it must contain, the things it must not say, and for
   saying so when the sources don't answer the question.
3. **Proposes** (`finder.py propose`): a candidate competes with the listed
   model closest to it in memory. It wins by scoring at least as well while
   using under 80% of the memory, or by scoring 0.05 more at about the same
   size. Winners are added to `models/catalogue.json` with `replaces`, the
   edit is checked against the apps' own rules, and a pull request is opened
   with the scores.

Merging that pull request is the one click. Nothing changes for readers until
it is merged.

## What it does not do yet

- **Android, Windows and Linux.** The Flutter app runs LiteRT-LM 0.14, and the
  current litert-community files need 0.18 or newer. LiteRT-LM builds are
  listed in the report only. Once the engine is updated, set
  `runtimes.litertlm.autoPropose` and add a load test.
- **New architectures.** `runtimes.mlx.architectures` lists the model types
  the app's mlx-swift-lm is known to run. Qwen 3.5, for one, is a new
  architecture (`qwen3_5`); add it after the app has been updated and checked
  with it, and the next run will propose it.

## Running it by hand

```sh
python3 tools/model_finder/finder.py discover --work work      # needs huggingface.co
python3 tools/model_finder/eval_mlx.py --models work/eval.json --out work/scores.json   # Apple silicon, pip install mlx-lm
python3 tools/model_finder/finder.py propose --work work       # edits models/catalogue.json, writes work/report.md
python3 tools/model_finder/finder.py validate                  # checks the list as the apps will
```

Or run the "Model check" workflow from the Actions tab.

The workflow needs **Settings > Actions > General > Allow GitHub Actions to
create and approve pull requests**.

## Later: automatic

When its picks have been right a few times, the pull request can merge itself
once the tests pass (auto-merge on the `model-check/` branches).
