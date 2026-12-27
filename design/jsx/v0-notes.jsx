(
    <div style={{ backgroundColor: '#FFFFFF', boxSizing: 'border-box', display: 'flex', flexDirection: 'column', fontSize: '12px', fontSynthesis: 'none', gap: '40px', lineHeight: '16px', MozOsxFontSmoothing: 'grayscale', overflow: 'clip', overflowWrap: 'anywhere', padding: '56px', WebkitFontSmoothing: 'antialiased' }}>
      <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', gap: '12px', width: '1128px' }}>
        <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '44px', fontWeight: 700, letterSpacing: '-0.02em', lineHeight: '48px' }}>
          Voice · notes for the builds
        </div>
        <div style={{ boxSizing: 'border-box', color: '#4A4A4A', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '16px', lineHeight: '24px', width: '820px' }}>
          One small window with one shape in its centre that shows the state: at rest, listening, thinking, speaking. Cobalt is your voice, ink is the app's. Nothing it heard or said is ever shown: no reply text, no transcript, no per-reply timing. You judge it by ear.
        </div>
      </div>
      <div style={{ alignItems: 'start', boxSizing: 'border-box', display: 'flex', gap: '40px', width: '1128px' }}>
        <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', flexShrink: 0, gap: '36px', width: '544px' }}>
          <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', gap: '10px', width: '544px' }}>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '18px', fontWeight: 600, lineHeight: '24px' }}>
              Design brief
            </div>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '13px', lineHeight: '20px', whiteSpace: 'pre-wrap', width: '544px' }}>
              Mood: editorial. Pure white with one cobalt moment. Candidates were gallery, foggy, mineral, chalky and editorial.<br />Palette: ground #FFFFFF · ink #111111 (the app, text) · cobalt #1F4FFF (your voice, the chosen option, Talk) · text grey #6B6B6B · dark grey #4A4A4A · placeholder #8A8A8A · control fill #F4F4F4 · hairline #EEEEEE · ring #C4C4C4 · empty dot #D9D9D9.<br />Type: Inter on these boards, because Paper's environment has no SF Pro. The build uses the macOS system font, so text rendering differs from the boards. Sizes as size/line height: 15/20 semibold (Talk, Stop) · 14/18 semibold (model name) · 13/16 medium (model control) · 13/18 (speech and voice rows) · 12/16 (model facts and state lines) · 12/16 semibold uppercase, tracking 0.06em (section headings).<br />Spacing: window content 420 × 560 points, no title bar or window chrome drawn. Padding 16 top, 40 bottom, 20 sides. Model control at the top, a 280 × 280 stage in the middle, a 380 × 96 controls block at the bottom. Picker: 420 wide, height fits its content, padding 20, 24 between sections.<br />Appearance: light only.
            </div>
          </div>
          <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', gap: '10px', width: '544px' }}>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '18px', fontWeight: 600, lineHeight: '24px' }}>
              Motion
            </div>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '13px', lineHeight: '20px', whiteSpace: 'pre-wrap', width: '544px' }}>
              The shape is two circles sharing one centre in the 280 × 280 stage: the core in front, the halo behind. One number, level, from 0 to 1, drives it: the microphone's input level while listening, the spoken voice's output level while speaking.<br /><br />Shape per state (diameters in points)<br />Idle: core 112, ink. Halo 112, clear. Nothing moves.<br />Listening: core 112, cobalt. Halo 112 + 120 × level, cobalt at 14% opacity. Drawn at level 0.6: halo 184.<br />Thinking: core cycles 96 to 112 and back, ink at 35% opacity. Halo equals the core, clear. Each way is easeInOut, 0.8 s; the period is 1.6 s; repeatForever(autoreverses: true). Phase 0 is 96, as drawn.<br />Speaking: core 96 + 64 × level, ink. Halo is the core + 40, ink at 10% opacity. Drawn at level 0.5: core 128, halo 168.<br />A level change animates with easeOut, 0.12 s.<br /><br />Transitions (colour, opacity and size together)<br />Idle to Listening, on Talk: easeOut, 0.2 s.<br />Listening to Thinking, on Stop at level 1, or when you stop talking at levels 2 and 3: easeInOut, 0.25 s.<br />Thinking to Speaking, when the first word is spoken: easeOut, 0.2 s.<br />Speaking to Idle at level 1, when the reply ends or on Stop: easeInOut, 0.3 s.<br />Thinking to Idle at level 1, on Stop: easeInOut, 0.3 s.<br />Speaking to Listening at levels 2 and 3, when the reply ends: easeInOut, 0.3 s.<br />Interruption, level 3 only: you start talking while it speaks, the voice stops and Speaking cuts to Listening: easeOut, 0.12 s.<br />Talk and Stop: the label swaps with no animation; the button's fill and border change with easeOut, 0.2 s.<br />Pause at levels 2 and 3: the shape goes to Idle with easeInOut, 0.3 s; the pause icon becomes a play icon and the label reads Paused. Clicking again returns to Listening.<br /><br />Reduced motion<br />With Reduce Motion on, nothing changes size. Listening: halo fixed at 160, its opacity 0.06 + 0.16 × level. Speaking: core fixed at 112, halo fixed at 152, its opacity 0.04 + 0.12 × level. Thinking: core fixed at 104, its opacity cycles 0.25 to 0.45 and back with the same 1.6 s period. Every transition is a 0.2 s linear cross-fade.
            </div>
          </div>
          <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', gap: '10px', width: '544px' }}>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '18px', fontWeight: 600, lineHeight: '24px' }}>
              A level that is not built yet
            </div>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '13px', lineHeight: '20px', width: '544px' }}>
              Its option stays in the Level row, with number and label in #B0B0B0, and does not respond to clicks. Below, as level 1 ships: options 2 and 3 disabled.
            </div>
            <div style={{ backgroundColor: '#F4F4F4', borderRadius: '10px', boxSizing: 'border-box', display: 'flex', gap: '2px', padding: '2px', width: '380px' }}>
              <div style={{ alignItems: 'center', backgroundColor: '#FFFFFF', borderRadius: '8px', boxShadow: '#1111111F 0px 1px 2px', boxSizing: 'border-box', display: 'flex', flexBasis: '0%', flexDirection: 'column', flexGrow: '1', gap: '2px', height: '52px', justifyContent: 'center' }}>
                <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '15px', fontWeight: 600, lineHeight: '18px' }}>
                  1
                </div>
                <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '12px', fontWeight: 500, lineHeight: '16px' }}>
                  Click to talk
                </div>
              </div>
              <div style={{ alignItems: 'center', borderRadius: '8px', boxSizing: 'border-box', display: 'flex', flexBasis: '0%', flexDirection: 'column', flexGrow: '1', gap: '2px', height: '52px', justifyContent: 'center' }}>
                <div style={{ boxSizing: 'border-box', color: '#B0B0B0', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '15px', fontWeight: 600, lineHeight: '18px' }}>
                  2
                </div>
                <div style={{ boxSizing: 'border-box', color: '#B0B0B0', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '12px', lineHeight: '16px' }}>
                  Hands-free
                </div>
              </div>
              <div style={{ alignItems: 'center', borderRadius: '8px', boxSizing: 'border-box', display: 'flex', flexBasis: '0%', flexDirection: 'column', flexGrow: '1', gap: '2px', height: '52px', justifyContent: 'center' }}>
                <div style={{ boxSizing: 'border-box', color: '#B0B0B0', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '15px', fontWeight: 600, lineHeight: '18px' }}>
                  3
                </div>
                <div style={{ boxSizing: 'border-box', color: '#B0B0B0', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '12px', lineHeight: '16px' }}>
                  Interrupt any time
                </div>
              </div>
            </div>
          </div>
          <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', gap: '10px', width: '544px' }}>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '18px', fontWeight: 600, lineHeight: '24px' }}>
              Prior art considered
            </div>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '13px', lineHeight: '20px', whiteSpace: 'pre-wrap', width: '544px' }}>
              From what is known of each product, not re-opened for this task.<br />ChatGPT's voice mode: one orb is the whole screen. Taken: a single central shape, and no text while talking.<br />Gemini's voice mode: a glow with a hold control. Taken: one small pause control for hands-free.<br />Siri's glow: light that follows the voice. Taken: motion driven by the voice's level. Not taken: gradients.<br />macOS dictation: a microphone mark that swells with input. Taken: the halo growing with the input level.<br />The SF Symbol waveform with a variable value: one number from 0 to 1 draws the mark. Taken: one level drives the whole shape. Not taken as the shape itself, since bars say "audio" but not whose turn it is.
            </div>
          </div>
        </div>
        <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', flexShrink: 0, gap: '36px', width: '544px' }}>
          <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', gap: '10px', width: '544px' }}>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '18px', fontWeight: 600, lineHeight: '24px' }}>
              What each level builds
            </div>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '13px', lineHeight: '20px', whiteSpace: 'pre-wrap', width: '544px' }}>
              Level 1, click to talk: V1 Idle, V2 Listening, V3 Thinking, V4 Speaking and V6 Picker. Stop on V3 and V4 ends the reply and returns to Idle.<br />Level 2, hands-free: V5, and the picker's Level row with option 2 enabled. Thinking and speaking reuse V3 and V4 with V5's controls (the pause button and its label) in place of the Stop button.<br />Level 3, interrupt any time: no new board. Interruption is motion only, described under Motion; option 3 becomes enabled.<br />The state cycle: Idle, Listening, Thinking, Speaking, then back to Idle at level 1, or straight back to Listening at levels 2 and 3.
            </div>
          </div>
          <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', gap: '10px', width: '544px' }}>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '18px', fontWeight: 600, lineHeight: '24px' }}>
              The picker
            </div>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '13px', lineHeight: '20px', whiteSpace: 'pre-wrap', width: '544px' }}>
              Presentation: a popover anchored to the model control, 420 wide, height fits its content. V6 draws the popover's content only. V6 is drawn with a hosted row chosen so the key field shows; V1 to V5 show another model's name in the control, which is data.<br /><br />Where each text comes from (fields of the models file voice-experiments writes)<br />Name: name.<br />Where it runs: where. mac reads "On this Mac", hosted reads "Hosted".<br />First word: first_word_s, one decimal, "First word in about N s", or "First word not measured" when null.<br />Quality: quality, 1 to 5, as five dots, rounded to the nearest half. A half is a dot whose left half is ink.<br />Cost: cost_month_usd. "Free" at 0, else "about $N a month".<br />Download: download_gb as "N GB". Hidden when 0.<br />The facts line joins these with " · ", in this order: where, first word, cost, download.<br />Speech to text rows: stt[].name.<br />Voice rows: the Mac's installed voices, read by the app, Premium and Enhanced first.<br /><br />Row state is the app's, not the file's<br />Chosen: the saved choice. Cobalt radio.<br />Ready: its runtime answers. Empty radio, no state line.<br />Needs setup: its runtime does not answer. "Needs setup", then one line from the runtime saying what to install (Ollama, llama.cpp, MLX, or Apple Intelligence turned off).<br />Needs a key: a hosted row with no key saved. "Needs a key". A chosen row can also need a key, as drawn.<br />The OpenRouter key section shows only while a hosted row is chosen. The field is a secure field; "Paste your key" is its placeholder.<br /><br />Fixed wording the build copies: Talk, Stop, Hands-free, Paused, Level, Click to talk, Hands-free, Interrupt any time, Model, On this Mac, Hosted, Free, Needs setup, Needs a key, OpenRouter key, Paste your key, Speech to text, Voice.<br /><br />Every figure and model name in V6 is invented for the drawing. voice-experiments measures the real ones at the same time; the build fills each row from its file.
            </div>
          </div>
          <div style={{ boxSizing: 'border-box', display: 'flex', flexDirection: 'column', gap: '10px', width: '544px' }}>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '18px', fontWeight: 600, lineHeight: '24px' }}>
              Details not drawn
            </div>
            <div style={{ boxSizing: 'border-box', color: '#111111', display: 'inline-block', fontFamily: '"Inter", system-ui, sans-serif', fontSize: '13px', lineHeight: '20px', whiteSpace: 'pre-wrap', width: '544px' }}>
              Pause while Thinking or Speaking, levels 2 and 3: the reply ends, the voice stops, and the shape goes to Idle, the same way as from Listening.<br />Paused: V5 with the shape as V1 draws it, the pause icon replaced by a play icon of the same size and colour (the SF Symbols pause.fill and play.fill in the build), and the label reading Paused.<br />Half quality dot: a 6 point dot, left half ink #111111, right half #D9D9D9. No row draws one.<br />A row with first_word_s null reads "First word not measured" in place of "First word in about N s".<br />Once a key is saved, no row reads "Needs a key", and the key field shows the saved key as secure dots.<br />Fixed fragments beside the fixed wording: the Level numbers 1, 2 and 3, "First word in about", "First word not measured", "about $", "a month" and "GB".<br />Sizes and colours not listed in the brief: Talk and Stop are 76 across; the pause button is 44 across with a 14 point icon; the Level control uses 15/18 semibold numbers and 12/16 labels; the key placeholder is 13/16; the Hands-free label is 13/16 in text grey; a disabled option is #B0B0B0. Every exact value is in the exported styles.
            </div>
          </div>
        </div>
      </div>
    </div>
  )
