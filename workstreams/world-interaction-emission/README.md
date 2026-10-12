# World interaction material state

Current vanilla crop, redstone and container interactions reuse their full existing input, world state, native geometry and inventory paths. This change carries the authoritative block’s actual emitted light into the existing material emission path, so powered lamps can use that path as well as changing their state texture. Shared model geometry remains immutable; water and lava pages keep their existing emission.

One Lua syntax check passed. Native lighting and the complete crop/redstone/container play sequence remain to be exercised in the combined package.
