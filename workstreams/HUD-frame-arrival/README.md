# Coalesced HUD frame arrival

Accepted frames notify the main queue through a coalesced signal. At most one wake timer waits for the existing frame-rate limit; the latest mailbox stays capacity one. The timer and arrival paths share the presentation deadline. Mode transitions, invalid boundaries and expired frames retain immediate original clear handling. Original 250ms freshness and identity, ownership, connection and mode checks remain.

One arm64/macOS13 Swift build completed with actual exit 0 and is reused in package 93. It removes avoidable polling-phase latency within the existing limit, not transport delays or main-thread stalls. Historical missing-screen captures have not been attributed to one unique cause; continuous gameplay display remains subject to live acceptance.
