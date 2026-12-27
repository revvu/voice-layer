# Judge rubric

Fixed before any reply was judged.
The judge sees one turn at a time (with the earlier turns of a conversation, for memory items) and every model's reply to it, shuffled under random ids.
It never sees which model wrote which reply.

Give each reply one overall score from 1 to 5 for how well it works as a spoken reply in a conversation, weighing:

1. **Answers what was said**: it responds to this turn, not a different question.
2. **Sounds natural spoken aloud**: plain conversational sentences; no lists, markdown, headings, emoji or symbols that a voice would read out awkwardly.
3. **Short enough to listen to**: one to three short sentences is ideal; long replies lose points even when good.
4. **Correct**: facts and arithmetic are right; no invented claims.
5. **Remembers** (memory turns only): it recalls what was said in the earlier turns.

Scale:

- **5**: a reply you would be glad to hear from a friend; answers, natural, short, correct.
- **4**: good, with one small flaw (a little long, slightly stiff, a minor imprecision).
- **3**: usable but clearly flawed (too long, awkward for speech, partly off-topic, a noticeable error).
- **2**: mostly fails (wrong, garbled, a list or markdown read aloud, or forgets on a memory turn).
- **1**: fails entirely (empty, nonsense, refuses, unrelated, or thinking text leaked into the reply).

A reply cut off at the token limit is judged on what a listener would hear.

Output, one JSON object per reply: `{"reply_id": "...", "score": <1-5>, "reason": "<one short sentence>"}`.
