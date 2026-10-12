# Native body and Minecraft appearance

Ordinary mobs reuse the shipped MC rigs, pose and native model modules. The visible mesh follows the current real MC row and scale. The original native surrogate is hidden only after the MC visual exists. Unsupported entities retain the existing captured renderer. Actual actor binding, complete scene readiness, world bounds and identity remain; hit range, HP and colliders are unchanged.

Four Lua syntax checks passed in one invocation. Actual display and ordinary combat remain to be verified in the combined main-play package.
