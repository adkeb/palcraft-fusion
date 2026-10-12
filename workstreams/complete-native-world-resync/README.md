# Complete native world transfer and resync

The native WebSocket FIFO now applies background TCP backpressure when full instead of silently dropping old rows. Poll remains nonblocking, and normal stop wakes any waiting receiver before joining it.

A valid, complete new snapshot BEGIN can start recovery across an actual reconnect gap. World records the real missing sequence and cancels pre-gap private plans; gaps inside BODY or END remain rejected. The original complete snapshot/commit/ACK path is unchanged.

The full four production native units and link passed once; the Lua syntax check passed once. Replaying the original stopped192 journal reproduced the baseline failure, then processed the valid full resync and original resource view2 with ACK still pending. No missing row or Native readiness was invented. Runtime resource entry, mining and return remain pending.
