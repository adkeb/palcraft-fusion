# Resource scene build wakeup

Waiting for an unfinished snapshot used to put the same section back onto the current frame’s native queue. The section now keeps its actual job and old native scene, and resumes when that snapshot swaps, cancels, is replaced or unloads. New deltas still use the existing queue.

The original END, full region, native collision/visual commit and travel readiness remain. One syntax check and one regression passed: two overlapping unfinished snapshots followed by their real ENDs, then a cancelled snapshot; final geometry and commit count matched the installed192 baseline. This is source verification; resource travel gameplay is still pending.
