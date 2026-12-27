# Dictation against OpenSuperWhisper: results

Verdict by the pass rule in README.md: **Build**: Voice: Parakeet v2 + edge steps.

The rule was committed in `7f70415e0865745b3f21728e85cc7e5f93a9ad84` at 2026-12-02T22:10:57-05:00; the earliest raw line was written at 2026-12-03T03:40:37Z.

Reference: OpenSuperWhisper v0.15.5's own TranscriptionService, unpatched (git diff of the checkout against the tag: 0 lines).

## Per side

219 clips scored of 219 (160 dictation clips, 59 read). W is word error on the words alone, over all scored clips; P keeps case and punctuation, over the dictation clips only. Word error is errors over reference words, pooled. Latency is warm, from the clip handed over to the text returned, on the server's Mac (Apple M1 Pro).

| Side | Clips scored | Errors | W % | P % | W read % | W dictation % | Median latency s | p90 latency s | Model on disk MB |
|---|---|---|---|---|---|---|---|---|---|
| OpenSuperWhisper v0.15.5 (reference) | 219 | 0 | 4.10 | 9.02 | 1.82 | 5.79 | 0.080 | 0.110 | 471 |
| Voice: Parakeet v2 + edge steps | 219 | 0 | 3.77 | 7.95 | 1.82 | 5.22 | 0.076 | 0.098 | 443 |
| Voice: Parakeet v3 + edge steps | 219 | 0 | 4.10 | 9.02 | 1.82 | 5.79 | 0.079 | 0.112 | 471 |
| Voice: Parakeet Ultra + edge steps | 219 | 0 | 4.10 | 8.85 | 2.03 | 5.63 | 0.080 | 0.112 | 615 |
| Voice: Parakeet v3, no edge steps | 219 | 0 | 5.08 | 10.60 | 1.61 | 7.64 | 0.081 | 0.115 | 471 |

## Differences from the reference

Each difference is candidate minus reference word error in points, with its 95% range from a paired bootstrap by text line (10,000 resamples, seed 20261202; 99 lines for W, 40 for P). The line is +1 point.

| Candidate | dW [range] | dP [range] | By the rule |
|---|---|---|---|
| Voice: Parakeet v2 + edge steps | -0.33 [-1.03, +0.29] | -1.07 [-2.48, +0.19] | passes |
| Voice: Parakeet v3 + edge steps | +0.00 [+0.00, +0.00] | +0.00 [+0.00, +0.00] | passes |
| Voice: Parakeet Ultra + edge steps | +0.00 [-0.47, +0.52] | -0.17 [-1.05, +0.76] | passes |
| Voice: Parakeet v3, no edge steps | +0.98 [-0.33, +2.93] | +1.58 [-0.66, +5.00] | not judged (shows what the edge steps are worth) |

Same text: Voice's v3 with the copied edge steps returned exactly the reference's text on 217 of 219 scored clips. Same model and steps on both, so this measures the copied steps and the FluidAudio 0.18.3 to 0.18.4 gap together.

## What ran

- OpenSuperWhisper v0.15.5 (tag v0.15.5, commit 9d35500), its TranscriptionService.shared.transcribeAudio(url:settings:) on each clip's file
- OpenSuperWhisper settings found: engine fluidaudio, model v3 (read from this server with defaults read ru.starmel.OpenSuperWhisper at the run: leftovers from an old install, not his laptop); custom dictionary, boosting, AI clean-up and remote fallback off
- OpenSuperWhisper side: FluidAudio 0.18.3, its core's pin, through a local SwiftPM mirror whose only changes are a local NemoTextProcessing binary and one sample-count log line that is off unless OSWREF_LOG_SAMPLES is set
- Voice side: FluidAudio 0.18.4, the version swift/sttbench and the app vendor; the gap is not measured on its own, but Voice's v3 with the copied edge steps against the reference (same model, same steps, the other FluidAudio) shows it, in RESULTS.md's same-text count
- Edge steps confirmed on the file path: for clip d01-msg-samantha (56155 samples in the file) OpenSuperWhisper handed FluidAudio 73755 samples, the file plus 0.3 s and 0.8 s of silence (73755 expected)
- OpenSuperWhisper's two native binaries (whisper and llama, sherpa-onnx) were built by osw-ref/setup.sh without Xcode (Makefile generator, arm64 only); the transcription path measured never calls them
- Clips: 59 LibriSpeech test-clean utterances (read speech, 5 to 20 s; one from each of its 40 speakers and a second from 19 of them, since test-clean has only 40) and 40 dictation lines each spoken by four Mac voices, trimmed tight with no silence around them
- The dictation clips are synthetic Mac voices (Samantha, Daniel, Karen, Moira) and the read clips are other people: his own voice is untested, and his own try once built is the real judgement

## Error lines

None: every side transcribed every clip.

## Where the reference and Voice: Parakeet v2 + edge steps differ in words (34 clips)

| Clip | Reference text | OpenSuperWhisper | Voice |
|---|---|---|---|
| ls-5142-33396-0042 | SO NO TALES GOT OUT TO THE NEIGHBORS BESIDES IT WAS A LONELY PLACE AND BY GOOD LUCK NO ONE CAME THAT WAY | So no tales got out to the neighbors. Besides, it was a lonely place, and by good luck no one came that way. | So no tales got out to the neighbours. Besides, it was a lonely place, and by good luck no one came that way. |
| ls-1995-1836-0000 | THE HON CHARLES SMITH MISS SARAH'S BROTHER WAS WALKING SWIFTLY UPTOWN FROM MISTER EASTERLY'S WALL STREET OFFICE AND HIS FACE WAS PALE | The Honourable Charles Smith, Miss Sarah's brother, was walking swiftly uptown from mister Easterley's Wall Street office, and his face was pale. | The Honourable Charles Smith, Miss Sarah's brother, was walking swiftly uptown from Mr. Easterly's Wall Street office, and his face was pale. |
| ls-7021-85628-0003 | NOW THIS KNIFE WAS A SPLENDID ONE THOUGH HALF THE BLADE WAS GONE AND THE HANDLE WAS A LITTLE CRACKED AND ANDERS KNEW THAT ONE IS ALMOST A MAN AS SOON AS ONE HAS A JACK KNIFE | Now, this knife was a splendid one, though half the blade was gone, and the handle was a little cracked, and Anders knew that one is almost a man as soon as one has a jack knife | Now this knife was a splendid one, though half the blade was gone, and the handle was a little cracked, and Anders knew that one is almost a man as soon as one has a jackknife. |
| ls-121-123859-0000 | YOU ARE MY ALL THE WORLD AND I MUST STRIVE TO KNOW MY SHAMES AND PRAISES FROM YOUR TONGUE NONE ELSE TO ME NOR I TO NONE ALIVE THAT MY STEEL'D SENSE OR CHANGES RIGHT OR WRONG | You are my all the world, and I must strive to know my sham and praises from your tongue, none else to me, nor I to none alive, that my steeled sense or changes right or wrong. | You are my all the world, and I must strive To know my shames and praises from your tongue, None else to me, nor I to none alive, That my steeled sense o'er changes right or wrong. |
| ls-8555-284449-0011 | THE GUARDS HAD A TERRIBLE STRUGGLE WITH THE GOAT WHICH WAS LOOSE IN THE ROOM AND STILL WANTED TO FIGHT BUT FINALLY THEY SUBDUED THE ANIMAL AND THEN THEY TOOK THE BOOLOOROO OUT OF THE FRAME HE WAS TIED IN AND BROUGHT BOTH HIM AND THE GOAT BEFORE QUEEN TROT WHO AWAITED THEM IN THE THRONE ROOM OF THE PALACE | The guards had a terrible struggle with the goat, which was loose in the room, and still wanted to fight, but finally they subdued the animal, and then they took the boolaroo out of the frame who was tied in, and brought both him and the goat before Queen Trot, who awaited them in the throne room of the palace. | The guards had a terrible struggle with the goat, which was loose in the room, and still wanted to fight, but finally they subdued the animal, and then they took the Boolooroo out of the frame he was tied in, and brought both him and the goat before Queen Trot, who awaited them in the throne-room of the palace. |
| ls-2094-142345-0015 | TO ALL APPEARANCE MOLLY HAD GOT THROUGH HER AFTER DINNER WORK IN AN EXEMPLARY MANNER HAD CLEANED HERSELF WITH GREAT DISPATCH AND NOW CAME TO ASK SUBMISSIVELY IF SHE SHOULD SIT DOWN TO HER SPINNING TILL MILKING TIME | To all appearance, Molly had got through her after dinner work in an exemplary manner, had cleaned herself with great dispatch, and now came to ask, submissively, if she should sit down to her spinning till milking time | To all appearance, Molly had got through her after dinner work in an exemplary manner, had cleaned herself with great despatch, and now came to ask submissively if she should sit down to her spinning till milking time. |
| ls-1089-134686-0015 | BUT THE DUSK DEEPENING IN THE SCHOOLROOM COVERED OVER HIS THOUGHTS THE BELL RANG | But the dusk, deepening in the schoolroom, covered over his thoughts. The bell rang. | But the dusk, deepening in the schoolroom, hovered over his thoughts. The bell rang. |
| ls-4992-41797-0009 | HENRY LORD WITH THE DEGREE OF PH D TO HIS CREDIT HAD BEEN PROFESSOR OF ZOOLOGY AT A NEW ENGLAND COLLEGE BUT HAD RESIGNED HIS POST IN ORDER TO WRITE A SERIES OF SCIENTIFIC TEXT BOOKS | Henry Lord, with the degree of PhD to his credit, had been professor of zoology at a New England College, but had resigned his post in order to write a series of scientific textbooks. | Henry Lord, with the degree of PhD to his credit, had been professor of zoology at a New England college, but had resigned his post in order to write a series of scientific text books. |
| ls-1320-122617-0035 | THEN HEAVING A HEAVY SIGH PROBABLY AMONG THE LAST HE EVER DREW IN PINING FOR A CONDITION HE HAD SO LONG ABANDONED HE ADDED IT IS WHAT I WOULD WISH TO PRACTISE MYSELF AS ONE WITHOUT A CROSS OF BLOOD THOUGH IT IS NOT ALWAYS EASY TO DEAL WITH AN INDIAN AS YOU WOULD WITH A FELLOW CHRISTIAN | Then, heaving a heavy sigh, probably among the last he ever drew, in pining for a condition he had so long abandoned, he added, It is what I would wish to practice myself, as one without a cross of blood.ough it is not always easy to deal with an Indian as you would with a fellow Christian | Then, heaving a heavy sigh, probably among the last he ever drew in pining for a condition he had so long abandoned, he added, It is what I would wish to practice myself, as one without a cross of blood, though it is not always easy to deal with an Indian as you would with a fellow Christian. |
| ls-6829-68769-0015 | SOMETIMES I'M THAT YEARNING FOR A SMOKE I'M NEARLY CRAZY AN I DUNNO WHICH IS WORST DYIN ONE WAY OR ANOTHER | Sometimes I'm that yearnin' for a smoke I'm nearly crazy, and I don't know which is worse, dying one way or the other. | Sometimes I'm that yearnin' for a smoke I'm nearly crazy, and I dunno which is worse, dyin' one way or the other. |
| ls-1995-1837-0019 | HE SAT DOWN WEAK BEWILDERED AND ONE THOUGHT WAS UPPERMOST ZORA | He sat down, weak, bewildered, and one thought was uppermost Zora. | He sat down, weak, bewildered, and one thought was uppermost Sora |
| ls-61-70970-0011 | AS ANY IN ENGLAND I WOULD SAY SAID GAMEWELL PROUDLY THAT IS IN HIS DAY | As any in England, I would say, said Gamewell proudly, that is, in his day. | As any in England, I would say, Said Kimwell proudly that is, in his day. |
| d05-msg-moira | Just landed. I'll call you from the taxi. | Just land it, I'll call you from the taxi. | Just landed, I'll call you from the taxi. |
| d06-msg-karen | Happy birthday, Mom! Hope you have a wonderful day. | Happy birthday, mom, hope you have a wonderful day. | Happy birthday, mum. Hope you have a wonderful day. |
| d09-email-samantha | Hi Sarah, thanks for sending the contract over. I've read it, and the only change I'd ask for is in section four, where the payment date should be the first of the month. | Hi Sarah, thanks for sending the contract over, I've read it, and the only change I'd ask for is in section 4, where the payment date should be the first of the month. | Hi Sarah, thanks for sending the contract over, I'd read it, and the only change I'd ask for is in section 4, where the payment date should be the first of them on. |
| d11-email-samantha | Unfortunately, I won't be able to make the offsite. Please send me the notes afterwards, and I'll catch up. | Unfortunately, I won't be able to make the offsite, please send me the notes afterwards, and I'll catch up. | Unfortunately, I won't be able to make the off-site. Please send me the notes afterwards, and I'll catch up. |
| d11-email-daniel | Unfortunately, I won't be able to make the offsite. Please send me the notes afterwards, and I'll catch up. | Unfortunately, I won't be able to make the if site. Please send me the notes afterwards, and I'll catch up. | Unfortunately, I won't be able to make the F site. Please send me the notes afterwards, and I'll catch up. |
| d11-email-karen | Unfortunately, I won't be able to make the offsite. Please send me the notes afterwards, and I'll catch up. | Unfortunately, I won't be able to make the if site, please send me the notes afterwards, and I'll catch up. | Unfortunately, I won't be able to make the of site, please send me the notes afterwards, and I'll catch up. |
| d11-email-moira | Unfortunately, I won't be able to make the offsite. Please send me the notes afterwards, and I'll catch up. | Unfortunately, I won't be able to make the if site. Please send me the notes afterwards, and I'll catch up. | Unfortunately, I won't be able to make the F-site. Please send me the notes afterwards, and I'll catch up. |
| d17-note-daniel | The bug only happens when the network drops during the upload. | The bug only happens when the net worth drops during the upload. | The bug only happens when the network drops during the upload. |
| d17-note-moira | The bug only happens when the network drops during the upload. | The bug only happens when the network drops during the upload. | The bugged only happens when the network drops during the upload. |
| d18-names-daniel | Ask Priya Ramanathan whether Joaquin can join the call. | Ask Priya Ramanath and whether Wakin can join the call. | Ask Priya Ramanathan whether Wakeem can join the call. |
| d18-names-karen | Ask Priya Ramanathan whether Joaquin can join the call. | Ask Priy Ramanathan whether Wakin can join the call. | Ask Priya Ramanathan whether Wakin can join the call. |
| d18-names-moira | Ask Priya Ramanathan whether Joaquin can join the call. | Ask Priyaramanath and whether Wakeen can join the call. | Ask Priyaramanathan whether Wakeen can join the call. |
| d19-names-samantha | Send the invite to Mei Lin, Oluwaseun Adeyemi, and Siobhan O'Connor. | Send the invite to Maylin, Aluwasunadiyemi, and Shivano Connor. | Send the invite to May Lin, Aluwasunadi Yemi, and Siobhan O'Connor. |
| d19-names-daniel | Send the invite to Mei Lin, Oluwaseun Adeyemi, and Siobhan O'Connor. | Send the invite to Mailin, Aluwasu Nadayemi, and Shivon O'Connor. | Send the invite to Mei Lin, Aluwasu Nadayemi, and Shivon O'Connor. |
| d19-names-karen | Send the invite to Mei Lin, Oluwaseun Adeyemi, and Siobhan O'Connor. | Send the invite to Mylin, Alu Wasunadi, and Shavano Konnor. | Send the invite to My Lin, Alu Wasun Adiemi, and Siobhan O'Connor. |
| d19-names-moira | Send the invite to Mei Lin, Oluwaseun Adeyemi, and Siobhan O'Connor. | Send the invite to Maylin, Aluwasoon Adayemi, and Siobhan O'Connor. | Send the invite to Ma Lin, Alu Wasun Adoyami, and Siobhan O'Connor. |
| d22-time-daniel | The flight leaves at 6:45 a.m. on March 23rd. | The flight leaves at 6.45am on the 23rd of March. | The flight leaves at 6:45 am on 23 March. |
| d22-time-karen | The flight leaves at 6:45 a.m. on March 23rd. | The flight leaves at 6.45am on March 23. | The flight leaves at 6.45 a.m. on March 23. |
| d29-number-samantha | The order number is 7 4 2 9 1, placed on the 2nd of June. | The order number is 74291, placed on the 2nd of June. | The order number is 74291, placed on 2 June. |
| d32-product-karen | The sign-in page uses Clerk, and the dashboard is built with Next.js. | The sign-in-page uses clock, and the dashboard is built with next.js. | The sign-in page uses Clark, and the dashboard is built with Next.js. |
| d35-product-daniel | Check whether the Clerk webhook fires when an organization is deleted. | Check whether the Clark webhook fires when an organization is deleted. | Check whether the clerk webhook fires when an organization is deleted. |
| d36-product-moira | I pushed the Next.js upgrade to GitHub, but the preview build failed. | I pushed the nextJ's upgrade to GitHub, but the preview build failed. | I pushed the next J's upgrade to GitHub, but the preview build failed. |
