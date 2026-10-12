# Enrollment after normal terminal marker cleanup

MC removes temporary atomic leg tags after forcing a completed/refunded terminal journal. Missing-box enrollment now verifies that original terminal row and its complete original debit/refund saved receipts, plus the actual stable current player file in the same world with the same UUID. It reports whether the current marker is present instead of requiring a retired temporary tag.

The original no-lease/no-effect Pal rejection, closed scheduling intent, released lease history, missing old saved box and newly paid saved box requirements remain. Ordinary transaction leg checks and native credit permits are unchanged.

One replay of the original captured refund/player records passed. New box enrollment and bidirectional exchange still require the live main-play flow. This external official CLI can run against installed dependencies without patching live Lua or restarting the game.
