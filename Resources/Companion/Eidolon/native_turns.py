"""Native event provenance around the pinned, unchanged Eidolon rules.

Eidolon joins early speech to the current user's turn. A screen observation is
not that user's turn: its first real follow-on must replace the narration.
"""
from turn_taking import TurnTaking, QueueTurn


class NativeCallTurns(TurnTaking):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
        self._application_turn = False

    def application_event(self, text):
        # Quiet admission is owned by the native controller. Never feed these
        # events through user_said, which would join unrelated input streams.
        return [QueueTurn(text)] if text and not self.ending else []

    def turn_started(self, text, origin='user'):
        if origin not in {'user', 'application'}:
            raise ValueError('unknown_turn_origin')
        self._application_turn = origin == 'application'
        return super().turn_started(text)

    def _follow_on(self, text):
        if text and self._application_turn:
            # _said is the pinned upstream's user-only accumulator. Leave its
            # cancellation/wait/voicing state intact, replacing only the input
            # that originated in our application, before upstream appends speech.
            self._said = []
            self._application_turn = False
        return super()._follow_on(text)
