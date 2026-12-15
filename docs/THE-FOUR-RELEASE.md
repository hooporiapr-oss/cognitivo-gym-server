# THE FOUR™ · Coordinated release sequence
Each step needs its own executive authorization. Stop at any failed check and roll back that step only.

| # | Step | Who | Check | Rollback |
|---|---|---|---|---|
| 0 | **Turn OFF Auto-Deploy** on Render service cognitivo-gym-server (Settings → Build & Deploy → Auto-Deploy: No). | Executive (Claude's Render access cannot change it) | Claude reads the setting back: autoDeploy = no | — |
| 1 | **Create the ruleset** "Protect production main" on cognitivo-gym-server: target the default branch; require a pull request with 0 approvals; squash merges only; require status check **Gym server tests**, up to date; block deletion and force push; no bypass. | Executive (GitHub blocks this API for Claude) | Claude verifies the ruleset is active | Disable the ruleset |
| 2 | Merge **gym-server PR #2** (CI). No deploy needed: it changes only the workflow. | Claude, after authorization | The check is green on main | Revert the PR |
| 3 | Run **fortress-MOBI PR #16** SQL (`database/security/20261215_legacy_guards.sql`). Its pre-flight stops if production changed. Then merge #16 as a record. The optional challenge file is NOT run. | Claude via the Supabase connector, after authorization | `PRE-FLIGHT OK`; the public key is denied on the 10 functions; the owner's admin panel still works | `20261215_legacy_guards_ROLLBACK.sql` |
| 4 | Run `sql/four_tier1.sql` (new tables and functions only; nothing existing is touched). | Claude, after authorization | The public key cannot read four_runs; four_leaderboard returns [] | The rollback block at the end of the file |
| 5 | Set **FOUR_SECRET** (a random value of 32+ characters) on the gym server. Merge **gym-server PR #1**. **Manual deploy.** | Executive sets the secret in Render; Claude merges and deploys after authorization | GET /four/estado → on:true; /jugador, /anotar and /tablero unchanged | Roll back to the previous deploy; the secret can be removed (the routes then answer four-off) |
| 6 | Merge **fortress-MOBI PR #12** (public entrance and Terms/Privacy), then **PR #17** (Tier 1 arena, rules, Terms/Privacy practice-rankings wording; stacked on #12). **Manual deploy** of fortress-MOBI. | Claude, after authorization | The integrity check is green; the entrance, the 4 stations, the finish panel, the rankings page and the rules page all load | Redeploy 5dfc8f2 (the current live version) |
| 7 | **iPhone Safari check** in production: play one full championship, save a name, try a refused name, check the rankings and rules pages, and an admin approve and remove-name. | Executive on iPhone, with Claude watching the records | The run appears as complete; the board is correct | Step 6 rollback |

Notes
- The gym server must not be merged to main while Auto-Deploy is on: a merge would go live immediately.
- The game works with no gym server: if /four is unreachable, the finish screen shows NOT RANKED and nothing else changes.
- Realm of Discovery is not touched by any step.
