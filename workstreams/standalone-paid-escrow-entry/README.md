# Candidate40 standalone paid escrow setup entry

The client feature flag is a fixed client-side declaration. The actual server composition is enabled and waits for a real paid escrow enrollment. This patch exposes the already-created standalone setup helper through the existing local queue and MCP tools; it does not enable or verify an exchange by changing flags.

Four existing operations are wired: `palworld_ai_escrow_setup_preview` (`player_uid`), then `palworld_ai_escrow_setup_submit`, `palworld_ai_escrow_setup_observe`, and `palworld_ai_escrow_setup_start_work` (the original `setup_id`, with the existing optional `request_id`). The original current-realm authorization runs before dispatch. The helper checks actual technology, carried 15 Wood/5 Stone, ordinary build/work RPCs, owner/world and WAL. It retains uncertain operation IDs rather than replaying a build.

After genuine normal work and save completion, the unchanged `mcp/escrow_enroll.py --standalone-scope <scope> --root <exchange-root> --level <selected-Level> --setup-id <original-id> --durable-dll <managed-durable-dll> --credit-dll <managed-credit-dll> --parser-vendor <codec-source>` validates and creates the original enrollment. The scope supplies Mac/Wine mappings. No Lab admission flag is added by this patch. Enrollment still records unverified credit/isolation until actual validation; the ordinary v3 guards are unchanged.

The unchanged `mcp/escrow_standalone_watch.py --scope <scope> --parser-vendor <codec-source> --watch` is the existing save/MC witness dependency. This patch does not start or supervise it. I07 still needs real paid setup, enrollment, credit/isolation validation and durable two-way gameplay; source checks are not that acceptance.

Only three sources changed. No installer/config/runtime/Saved/credentials/Game/GUI/RPC/Git/network action occurred. Original 42 requirements, material quantities, UID authority and save witnesses are unchanged. One bounded original request-producer check plus Python AST/Lua loadfile syntax passed; Lua code was not executed, and no production build or new fixture framework ran.
