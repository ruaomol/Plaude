Eidolon-SC companion integration

Source: https://github.com/Sallyn0225/eidolon-sc
Pinned revision: d952a11730be905408dc3fcbc8131e7ecd5dc09a
License: GNU Affero General Public License v3.0 (LICENSE-AGPL-3.0).

turn_taking.py retains the upstream implementation, with only its Lang type
import replaced by the identical Literal declaration. Tests/Eidolon/test_upstream_turn_taking.py
is the upstream test suite, retained unchanged. reach_out_policy.py adapts the
timing constants, night/morning calculation and eligibility rules in reach_outs.py
to a single native user. policy_worker.py is the local transport adapter.

The native call orchestration derives from CallTurns in backend/src/eidolon/call.py;
the call lifecycle/controls derive from frontend/src/components/conversations/CallLayer.tsx.
No Shiny Colors artwork, voices, ASR, credentials or cloud services are included.
The source snapshot, hashes and integration notes are in Artifacts/eidolon-research.

Call-ending follows the pinned CallTurnRecorded / CallOutcome.she_hangs_up /
CallTurns._end lifecycle. The desktop decision arrives through Hermes' existing
plugin registry as end_voice_call, then uses unchanged TurnTaking.call_ending
after final audio and captions settle. Cloud billing and affinity scoring are
not imported. The additional outcome sources and hashes are retained in the
research snapshot. Ordinary-chat proactive scheduling has been removed; only
connected calls admit an initiative through the original turn-taking queue.
