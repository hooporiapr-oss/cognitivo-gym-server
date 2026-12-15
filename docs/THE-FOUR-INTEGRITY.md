# THE FOUR™ · Competitive integrity

## Tier 1 · Practice rankings (this release)
Status: built, tested, not released.

Tier 1 is **practice rankings only**. No Tier 1 result is ever presented as an official or verified championship result.

- Every public surface carries the label **PRACTICE · NOT OFFICIAL**: the finish-screen panel, the rankings page badge and footer, the competitor rules, the Terms and the Privacy Policy.
- Tier 1 results carry no right to prizes or titles.
- What the server already does:
  - run tokens are bound to the device;
  - stations must arrive in order;
  - each station needs a minimum time since the last one;
  - there is a maximum run length;
  - there is an hourly run cap per device and a per-minute rate limit per IP;
  - per-station score ceilings flag a run for review;
  - the total is computed by the server;
  - flagged runs stay off the board until an admin approves them.
- What Tier 1 cannot prove:
  - The scores are produced in the browser, so a determined person can still submit invented numbers that pass the timing rules. Tier 1 makes this slow and visible but cannot prevent it.
  - That is why Tier 1 is labelled practice.

## Tier 2 · Official championships (requirements; not built)
Nothing may be called an official or verified result until every item below is in place and tested.

1. **Server-issued challenges.** The server generates each station's sequence and timing (its seed) at the start of the station. The client cannot choose or repeat a seed.
2. **Input recording.** The client sends the player's inputs with their timestamps, not a score.
3. **Server replay.** The server replays the inputs against its own seed with the same game rules, and computes the score itself. Any mismatch fails the run.
4. **Timing and sequence validation.**
   - Human reaction-time bounds on inputs.
   - Station durations match the 60-second format.
   - Stations come in the correct order, with no gaps or overlaps.
5. **Automation detection.**
   - Statistical checks on input timing, such as impossible regularity, inhuman speed or repeated identical patterns.
   - Device and session consistency.
   - Duplicate-device and multi-account detection.
6. **Verified competitors.**
   - Each competitor is a registered adult (18+), one account per person, with identity confirmed for prize events.
   - Nicknames follow the PURE PLAY Code.
7. **Events.** Official results exist only inside a declared event with:
   - published rules, start and end times, and eligibility;
   - the tier-2 run format, linked by event_id.
8. **Human review and audit.**
   - Top results are reviewed before they are published.
   - An immutable audit log records every submission, review decision and moderation action, including who acted and when.
   - Results can be withdrawn, with the reason recorded.
9. **Disputes.** There is a published process to report and appeal a result.
10. **Database separation.** The `four_runs.tier` column already separates tier 1 and tier 2. Official boards read tier 2 only.

## PURE PLAY Code enforcement (built in this release)
- Nicknames:
  - optional;
  - 3–16 characters;
  - one per run;
  - reserved official words refused.
- Offensive, bullying, hateful, sexual and violent terms are refused in English and Spanish, including look-alike spellings with numbers or symbols. The list is kept in `four_nickname_ok()` in `sql/four_tier1.sql`.
- Admins can remove any name (`four_admin_nickname`). The run then shows PLAYER-XXXX and cannot be renamed. Admins can also hide or flag any run.
- There is no public chat and no direct messaging anywhere in THE FOUR.
