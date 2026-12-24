# Caption quality

## Phase 1

The open clause is the unit of translation. A second word budget in the
translator can change the meaning of that clause. Keep one backstop in
ClauseBuffer, and let the bar wrap the result independently. Unified already
removes finished sentences from its cumulative transcript. Mark that boundary
explicitly so repeated openings do not look like revisions.

Replay synthetic hypotheses through the real session and presentation model.
Measure erased words within each utterance, first text, first lasting correct
prefix and exposure to a wrong verb. Try holding just the unconfirmed end of
a longer draft for one update, with a timeout. Finals always win. Keep the
last settled pair readable during a burst, with only one successor waiting.
The transcript remains the complete, bounded record.

## Phase 2

Keep English Unified as the default. Carry a source language independently
of the reading language. Check installed translation directions and fall back
to the original for uncertain, unavailable or identical languages. Evaluate
one opt-in local recogniser against the pinned dependency and synthetic speech
before making any claim about language coverage or latency.

### Phase 1 observations

On macOS 26.5.2 with Swift 6.3.1, both the single update and the growing
21-word example dropped the first word at the translator on the old code.
Both now deliver it. A 103-word burst previously left 78 words pending.
It now closes four 25-word blocks and retains three words.

In CaptionReplayTests the fake translations arrive at 200, 600 and 1000 ms
of **synthetic** time. The old bar showed the wrong verb for the first
400 ms interval, erasing 1/5 words. The new bar shows the same lasting
two-word prefix at 200 ms, the corrected verb at 600 ms and the final at
1000 ms, with 0/5 erased. The separate number correction still replaces
3/3 words. No Apple translation quality or acoustic latency is inferred.
A correct, unconfirmed last word can now wait 450 ms during a pause.
An error before the last word can still be displayed.

Light and dark previews at 560 pt and Large lost the middle of the source
and the end of the translation before the change. The complete pair now
wraps to four plus five lines. The window test also caught a 135 pt frame
for a 363 pt constrained view. Giving the host its real width fixes that.
An immediately following answer used to replace the long pair right away.
Settled pairs now stay for 0.9–3 seconds depending on length. Only the
latest waiting final survives a burst in the bar. All remain in history.
The cost is a taller panel and a delay for the next speaker. A full reading
time for every line is not guaranteed.

Phase 1 passed 70 targeted tests and the repository check (200 tests,
core purity, release build, signing and portable launch).
