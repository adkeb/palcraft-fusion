# Owned HUD visibility refresh experiment

A real menu frame contained the full crafting GUI while the owned HUD had correct bounds, level and alpha but WindowServer reported it offscreen. The application was not hidden. This experimental source retries window order-in at most once a second when a fresh, eligible owned surface is logically visible but occlusion-visible is false. It retains the real frame and original guards; it does not activate another app or change the Space, level or geometry.

Two existing status hints report occlusion visibility and active Space; neither proves displayed pixels. The original Swift arm64/macOS13 build completed once with exit 0. Candidate 86 contains only the resulting HUD binary and its material metadata changes. Actual menu display, continuous stability and resource travel remain pending. The underlying OS cause is not yet proven.

Candidate 86 subsequently completed the normal same-world startup and full pipeline. One settled windowed game capture showed the real HUD, handheld item and operation guide; AppKit occlusion visibility and active Space were true. The first right click targeted a wooden wall rather than the workbench. Resource travel and broader display stability remain pending; this result does not prove the unique OS cause.
