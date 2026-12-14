# VLM spike results (Task 0)

Date: 2026-12-13. Device: iPhone 14 Plus (iPhone14,8, A15, 6 GB), iOS 27.3. Free Apple ID signing via xtool, built on Linux.

## Verdict: FAIL (gate not passed)
- **Usable JSON for 2 or more of 3 photos: PASS** for both Qwen2.5-VL-3B and SmolVLM2-2.2B, on GPU and on CPU.
- **Job completes in the background: FAIL.** `BGContinuedProcessingTask` never ran: `submit()` succeeded, but the launch handler was never called. Details below.
- Per the brief: stop. Continue only with Tasks 1–7 and 11 until the owner decides.

## Runtime
- llama.cpp release **b13171** XCFramework, linked as `.binaryTarget(url:checksum:)`:
  - URL: `https://github.com/ggml-org/llama.cpp/releases/download/b13171/llama-b13171-xcframework.zip`
  - SHA-256: `63ce4af225bd12da9bfde5afe81bcb4e98c9e18a7d8ca6781e8dbc978870a271` (matches GitHub's asset digest)
  - Contains `ios-arm64` and `macos-arm64_x86_64` slices only (no simulator). Headers include `mtmd.h` and `mtmd-helper.h`. MinimumOSVersion is 16.4.
  - xtool builds it with `XTOOL_BUILD_SYSTEM=native`, and copies and signs `Frameworks/llama.framework` automatically.
- **Metal works.** The log shows `ggml_metal_library_init: using embedded metal library`, so the shaders are compiled at runtime. `GGML_METAL_EMBED_LIBRARY` is baked into the prebuilt framework; the app sets nothing.
- **Cost of runtime shader compilation:** about **25 s** at first backend init (`fa_f8_e4m3` 10.8 s, `fa_f16` 12.3 s). Do it lazily, or pre-warm it off the main thread.
- API notes for b13171:
  - `llama_decode` and `llama_batch_get_one` are deprecated in favour of `llama_process` and `llama_batch_ext_*`. They still work, with warnings.
  - `mtmd_helper_bitmap_init_from_file` now returns a `mtmd_helper_bitmap_wrapper`.
  - Qwen2.5-VL uses M-RoPE, so pass explicit positions (`new_n_past` from `mtmd_helper_eval_chunks`) when decoding.
- Settings used:
  - Context: `n_ctx` 4096, `n_batch` 2048, `n_ubatch` 512, 4 threads, greedy sampling, max 1024 new tokens. Prompt verbatim from the brief, using the model's chat template.
  - GPU mode: `n_gpu_layers` 999, mtmd `use_gpu` true.
  - CPU mode: an empty `devices` list, `n_gpu_layers` 0, `offload_kqv` and `op_offload` false, mtmd `use_gpu` false.
  - Default image-token limits. Photos are 960 px wide.

## Models
### Gemma 3n E2B: rejected
- No mmproj (vision projector) GGUF exists in ggml-org, unsloth or bartowski. The ggml-org README says "This version does not contain multimodal support".
- Q4_K_M is 3.03 GB (unsloth), over the 2 GB limit.

### Qwen2.5-VL-3B-Instruct (ggml-org, commit `5037fcf163dd95d1e41d1974465f0898ed108ca2`)
- Licence: **Qwen Research License (non-commercial)**. The upstream `Qwen/Qwen2.5-VL-3B-Instruct` says `license: other / qwen-research`; the ggml-org card's "apache-2.0" is wrong. Personal, non-commercial use is allowed.

| file | URL | bytes | SHA-256 |
|---|---|---|---|
| Q4_K_M model | https://huggingface.co/ggml-org/Qwen2.5-VL-3B-Instruct-GGUF/resolve/5037fcf163dd95d1e41d1974465f0898ed108ca2/Qwen2.5-VL-3B-Instruct-Q4_K_M.gguf | 1929901056 | `d02fe9b69ad8cadbbd228e387667af66612c44bed29ffc8eb1e7caf9ac486c12` |
| mmproj Q8_0 | https://huggingface.co/ggml-org/Qwen2.5-VL-3B-Instruct-GGUF/resolve/5037fcf163dd95d1e41d1974465f0898ed108ca2/mmproj-Qwen2.5-VL-3B-Instruct-Q8_0.gguf | 844757728 | `980c9b2f78c04e6cff93d277ada09e768394f112d75db3b4e9dea8a69f9fb904` |

### SmolVLM2-2.2B-Instruct (ggml-org, commit `1bc3c9f74ceafd4c8d4411cc9cf188bba3798f91`), Apache-2.0

| file | URL | bytes | SHA-256 |
|---|---|---|---|
| Q4_K_M model | https://huggingface.co/ggml-org/SmolVLM2-2.2B-Instruct-GGUF/resolve/1bc3c9f74ceafd4c8d4411cc9cf188bba3798f91/SmolVLM2-2.2B-Instruct-Q4_K_M.gguf | 1112602656 | `0cf76814555b8665149075b74ab6b5c1d428ea1d3d01c1918c12012e8d7c9f58` |
| mmproj Q8_0 | https://huggingface.co/ggml-org/SmolVLM2-2.2B-Instruct-GGUF/resolve/1bc3c9f74ceafd4c8d4411cc9cf188bba3798f91/mmproj-SmolVLM2-2.2B-Instruct-Q8_0.gguf | 592523200 | `ae07ea1facd07dd3230c4483b63e8cda96c6944ad2481f33d531f79e892dd024` |

All four SHA-256 values were computed locally and match the Hugging Face LFS oids.

## Sample photos (Wikimedia Commons, 960 px thumbnails)
1. `meal1`: "Dinner meal - MyPlate 20210810-FNS-UNC-0017.jpg" (USDA, public domain). Fish tacos, orange wedges, black bean and corn salad, glass of milk.
2. `meal2`: "Girl dinner.jpg" (CC0). Boiled eggs, olives, sardines, pearl onions, capers, cheese, roasted pepper.
3. `meal3`: "NCI Visuals Food Meal Dinner.jpg" (NCI, public domain). Roast beef, green beans, new potatoes, strawberries with yogurt, coffee.

## Foreground measurements
- At launch, `os_proc_available_memory()` reported 3065 MB.
- "Peak" is the highest `phys_footprint` seen, sampled every 50 ms. "min avail" is the lowest `os_proc_available_memory()` seen.
- Models were mmapped. "Prefill" covers image encoding plus prompt decoding, up to the first generated token.

| model / mode | load | photo | image tok | prefill | gen tokens / time | tok/s | total | usable JSON |
|---|---|---|---|---|---|---|---|---|
| Qwen GPU | 6.3 s | meal1 | 748 | 13.0 s | 213 / 17.2 s | 12.4 | **30.2 s** | yes (4 items) |
| | | meal2 | 1156 | 20.6 s | 274 / 22.0 s | 12.5 | **42.5 s** | yes (5) |
| | | meal3 | 782 | 15.3 s | 1024 / 91.6 s | 11.2 | 107.0 s | **no**: looped "strawberries" until the cap |
| Qwen CPU | 1.9 s | meal1 | 748 | 74.2 s | 214 / 26.3 s | 8.2 | 100.5 s | yes (4) |
| | | meal2 | 1156 | 97.1 s | 279 / 34.3 s | 8.1 | 131.4 s | yes (5) |
| | | meal3 | 782 | 70.6 s | 1024 / 270.8 s | 3.8 | 341.4 s | **no**: same loop |
| Smol GPU | 2.2 s | meal1 | 567 | 14.3 s | 1024 / 48.3 s | 21.2 | 62.6 s | **no**: repeated items until the cap |
| | | meal2 | 810 | 20.5 s | 505 / 24.1 s | 20.9 | 44.6 s | yes (10, with duplicates) |
| | | meal3 | 567 | 14.5 s | 179 / 8.2 s | 21.9 | 22.7 s | yes (4, no `confidence` key) |
| Smol CPU | 0.8 s | meal1 | 567 | 70.3 s | 359 / 30.4 s | 11.8 | 100.7 s | yes (6, duplicates) |
| | | meal2 | 810 | 97.8 s | 1024 / 108.0 s | 9.5 | 205.8 s | **no**: loop |
| | | meal3 | 567 | 69.5 s | 176 / 14.3 s | 12.3 | 83.8 s | yes (4, no `confidence`) |

| model / mode | footprint after load | peak footprint | min available |
|---|---|---|---|
| Qwen GPU | 1102 MB | 1349 MB | 1722 MB |
| Qwen CPU | 1089 MB | 1639 MB | 1432 MB |
| Smol GPU | 1574 MB | 1596 MB | 1475 MB |
| Smol CPU | 1433 MB | 1557 MB | 1497 MB |

- Memory is comfortable. The peak was 1.64 GB, against roughly 3 GB available per app. No jetsam kills occurred.
- Timing: only Qwen on GPU meets the ≤ 60 s target, and only on photos that terminate. Every CPU run takes 84–341 s per photo, because CPU prefill alone is 70–98 s.
- Quality: the JSON parses, but the nutrition numbers are weak.
  - Qwen fills in near-template values (100 g, 100 kcal) for many items.
  - SmolVLM2 duplicates items and hallucinates some (e.g. "mushroom").
  - Both models fall into repetition loops on 1 of 3 photos.
  - The production prompt and decoder need:
    - a repetition penalty, or grammar/JSON-schema constrained sampling
    - stop-on-`]` / stop-on-closing-fence
    - de-duplication
    - nutrition values from the bundled food database rather than from the model (use the model for names and grams only).

### Raw outputs (usable cases, verbatim)
Qwen GPU, meal1:
```json
[
	{"name": "fish taco", "grams": 50, "kcal": 100, "protein": 20, "carbs": 5, "fat": 5, "confidence": 0.9},
	{"name": "corn salad", "grams": 50, "kcal": 100, "protein": 10, "carbs": 10, "fat": 5, "confidence": 0.9},
	{"name": "orange", "grams": 50, "kcal": 50, "protein": 0, "carbs": 10, "fat": 0, "confidence": 0.9},
	{"name": "milk", "grams": 200, "kcal": 100, "protein": 3, "carbs": 5, "fat": 5, "confidence": 0.9}
]
```
Qwen GPU, meal2:
```json
[
	{"name": "olives", "grams": 100, "kcal": 100, "protein": 2, "carbs": 2, "fat": 2, "confidence": 0.8},
	{"name": "hard-boiled eggs", "grams": 100, "kcal": 100, "protein": 6, "carbs": 0, "fat": 6, "confidence": 0.9},
	{"name": "smoked salmon", "grams": 100, "kcal": 100, "protein": 10, "carbs": 0, "fat": 10, "confidence": 0.8},
	{"name": "cheese", "grams": 100, "kcal": 100, "protein": 10, "carbs": 0, "fat": 10, "confidence": 0.9},
	{"name": "pickled vegetables", "grams": 100, "kcal": 100, "protein": 2, "carbs": 2, "fat": 2, "confidence": 0.8}
]
```
Qwen GPU, meal3, first lines; it then repeats the strawberries line until the 1024-token cap:
```
[ {"name": "green beans", "grams": 100, "kcal": 100, ...}, {"name": "red potatoes", ...}, {"name": "roast beef", ...},
  {"name": "strawberries", "grams": 100, "kcal": 100, "protein": 2, "carbs": 2, "fat": 0, "confidence": 0.9}, (repeated) ...
```
Qwen CPU, meal1 and meal2: the same items as GPU, with slightly different numbers. meal2 has "capers" in place of "pickled vegetables".

SmolVLM2 GPU, meal3:
```json
[
    {"name": "beef", "grams": 150, "kcal": 400, "protein": 25, "carbs": 0, "fat": 25},
    {"name": "green beans", "grams": 10, "kcal": 40, "protein": 3, "carbs": 10, "fat": 0},
    {"name": "potatoes", "grams": 10, "kcal": 20, "protein": 2, "carbs": 20, "fat": 0},
    {"name": "strawberries", "grams": 10, "kcal": 60, "protein": 3, "carbs": 15, "fat": 0}
]
```
SmolVLM2 GPU, meal2: 10 items, with egg, onion, mushroom and olive each listed twice, then red pepper and paprika.

## Background test (BGContinuedProcessingTask)
- `BGTaskScheduler.supportedResources.contains(.gpu)` is **false** on this A15 iPhone (raw value 0).
- The free-team provisioning profile grants only `application-identifier`, `team-identifier`, `get-task-allow` and `keychain-access-groups`.
  - `com.apple.developer.background-tasks.continued-processing.gpu` was requested through `entitlementsPath`. xtool silently drops it for free teams, and at runtime it is `absent`.
  - **No background GPU on this phone with free signing.** Background work would have to run on the CPU.
- On device, xtool rewrites the bundle ID to `XTL-5S7UXA9GH7.com.sasha.strength.vlmspike`. Both `com.sasha.strength.vlmspike.analyze` and `XTL-5S7UXA9GH7.com.sasha.strength.vlmspike.analyze` were in `BGTaskSchedulerPermittedIdentifiers`, and `register(forTaskWithIdentifier:)` returned true for both.
- **Attempt 1** (brief ID, strategy `.fail`, CPU): `submit()` returned without an error. The launch handler **never ran**:
  - no "task launched" log line
  - no results file
  - the expiration handler never fired
  - no Live Activity appeared

  The app went to the background 2 s later and nothing happened.
- **Attempts 2–4** (XTL-prefixed ID first, default `.queue` strategy, CPU; the owner ran it 3 times, twice with the phone locked and once unlocked): the owner reports that all three failed. The on-device log for these attempts could not be read: from then on every USB connection failed with `lockdownd Mux error (-8)`, even after the owner reported the phone unlocked. The host syslog capture stalled 11 s after the app launched. So the retries have no logged detail beyond the owner's report.
- **Cause:** - Attempt 1 is proven: the system accepted `submit()` but **never started the task**. The launch handler never ran, expiration never fired, there was no crash, and there was no memory pressure; this happened in the foreground, before Home was pressed.
- It was **not** killed for GPU use: the work was CPU-only and never began. It was **not** killed for memory: nothing was loaded.
- For attempts 2–4 there are no logs. Given attempt 1, the most likely explanation is the same silent non-start. The exact reason iOS drops the request is not known. Untested candidates:
  - the free/sideloaded signing (team-prefixed bundle ID)
  - the identifier format: Apple's sample uses `<bundle-id>.<task>`, and WWDC25 material uses wildcard identifiers such as `<bundle-id>.export.*` with a dynamic suffix
- **Can it hand off from foreground GPU to background CPU?** - **Not with the evidence we have.** On this phone the background half could only ever be CPU, because `supportedResources` has no `.gpu` and the entitlement can't be provisioned on a free team. Even CPU-only continued processing never started in any of the 4 attempts.
- The spike does **not prove** that background execution is impossible with free signing. It proves only that it did not work with the configurations tried, and the root cause is unconfirmed.
- If it ever works, a handoff can't be a seamless continuation: Metal work submitted from the background is not allowed without the GPU resource. The job would have to checkpoint, then reload the model in CPU mode (load 1.9 s) and redo the prefill (70–98 s CPU).
- At CPU speeds of 84–341 s per photo, the background path would be slow even if the task ran.

## Recommendation
- Best foreground option: **Qwen2.5-VL-3B Q4_K_M + Q8_0 mmproj on the GPU**. About 30–43 s per plate photo, peak about 1.35 GB, and the best item recognition.
  - Its licence is non-commercial. SmolVLM2 on GPU (Apache-2.0, 23–63 s) is the fallback if that matters.
  - Production needs constrained or stop-aware decoding to remove the repetition loops.
- CPU-only inference (84–341 s per photo) is too slow to be the main path. Background analysis is not available on this phone with this signing setup.
- The owner must decide whether to keep the feature foreground-only (analysis runs while the app is open, with a progress card) or drop or redesign the background requirement.
