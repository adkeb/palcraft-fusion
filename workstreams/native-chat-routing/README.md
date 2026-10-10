# Candidate65 native chat routing

Baseline is frozen candidate64’s selected `host-initial-capture` renderer (`0a09ad85cd45bd8ede26db96bf8f98bd9c8cd6d5c785a430c6628b86fb3228a7`). All 22 complete source members match `host-initial-capture-provenance/source/` in its frozen source bundle before this patch.

Only `render/controls.cpp` changes. In live MC build mode with no guest menu, the first physical T keydown now enters the same `gui_key` queue used by an open screen. The unchanged MC ClientInput handler matches vanilla keyChat and opens the real ChatScreen. T repeats are swallowed until screen feedback. The opening T character is swallowed once, including when screen feedback arrives first. The original menu feedback, text, Enter, queue flush, and authorization gates remain the input path.

The original hook already swallowed keydown/up and WM_CHAR during MC ownership; this patch does not establish a duplicate Pal input or Pal-freeze root cause. The separate real MC crash correction belongs to MC65. Physical chat, command submission, or Pal responsiveness requires the sole runtime owner’s acceptance.

F5/E/F8, focus release, Shift/sneak, attack/use, native camera, host warp ownership, snapshot ABI, and the 8ms worker are preserved. From `writeSnapshot` through the remainder of controls.cpp the source is byte-identical; all other complete source files and the three reused native objects are exact baseline.

One local Zig controls compile and one complete DLL link actually returned 0, nice19, concurrency1. The source task performed no download, live GUI, RPC, launcher, game runtime, network, installation, or push. Seven exports, import module list, AMD64 PE format, and 80-byte PALINP15 snapshot ABI passed review. Public build pins and limits are in `SOURCE.json`; private local compiler receipts and logs are excluded.

`source/` contains complete renderer-build provenance, including unchanged baseline HUD/helper source. Integration changes only the native render DLL slot; these unchanged provenance files do not authorize replacing current HUD or launcher payloads. The private complete-source archive hash is recorded in `SOURCE.json`.
