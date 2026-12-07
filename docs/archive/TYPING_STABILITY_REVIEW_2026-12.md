# Fast-Typing Stability Review

Date: **2026-12-07**

Source baseline: **`a18314e3bde541e52fa303c658f8093f2bd23335`**.

## Outcome and scope

**Improve presentation incrementally; preserve the existing input contracts.** There are concrete mechanisms that could explain flashing, but the affected application, field, and visible symptom have not yet been identified. This review does not claim a reproduced cause or measured speedup.

The initial investigation covered inline composition, transparent prediction timing, candidate rendering, relevant regression tests, Apple documentation, and the Squirrel input method's implementation. That phase changed no production code, Mac settings, input-source selection, installed application, registrations, or services; this document was its only working-tree addition. The baseline findings below are preserved, followed by the separately authorized implementation update. No commit or push occurred during that initial phase.

### Repository and installation verification

- Both configured remotes were fetched successfully.
- Local `main` and tracked `github/main` (`ByteCaprice/SmartType`) have identical commits: **0 ahead / 0 behind**, with no tracked-file differences.
- `origin/main` (`mgxv/SwiftType`, the original upstream) is 16 commits behind this checkout. It is not the tracked product branch; resetting to it would discard product changes.
- Before this review was added, the working tree was clean.
- The existing read-only diagnostic reports installed build **`20261030015531`**, a valid signature, and `x86_64 arm64` architectures. The running executable is the installed `~/Library/Input Methods/SwiftType.app/Contents/MacOS/SwiftType`.
- Observed OS: **macOS 27.2.1 (26B131)**. No custom compatibility overrides were reported.
- Git equality verifies the checkout, not the installed binary's exact source provenance. A build number and valid signature alone do not prove that mapping.

## 1. Transparent prediction deliberately hides and reopens the popup

**Confirmed code behavior**

In transparent clients such as Chrome, each letter is committed immediately, then schedules a prediction refresh:

- `Input/Controller/InputControllerTransparentPrediction.swift:252-270,345-369`
- `Input/Controller/InputController.swift:54-58`: debounce is **75 ms**.
- `Input/Controller/InputControllerStateManagement.swift:13-18`: cancellation invalidates the prediction snapshot and immediately hides the candidate window.

Consequently, when results are available, this sequence is possible:

1. A pause lets candidates appear.
2. The next letter hides them immediately.
3. Another pause of at least the debounce interval, plus processing time, lets new candidates appear.

Typing around this interval can repeatedly toggle popup visibility. Continuous faster bursts instead tend to postpone its appearance until the burst ends. This is a strong explanation for **candidate-popup** flashing in transparent clients, not proof of flashing inside the document or in an inline client.

**Important tradeoff:** hiding also disables old candidates. `Tests/Input/InputControllerTransparentPredictionTests.swift:156-218,561-585` explicitly covers burst coalescing, hiding on a new generation, and literal Space before refresh. Removing the hide, shortening the delay, or keeping old candidates selectable would change timing or stale-candidate behavior; none is an unconditional behavior-preserving fix.

**Recommendation:** first establish whether this matches the reported symptom. Any later presentation-continuity experiment must invalidate selection, Space targets, and accessibility actions immediately, retain generation/buffer/client/cursor checks, and preserve fast-Space literal behavior. Separating a noninteractive visual shell from actionable candidates is a possible design, not a small unconditional fix; defer it until justified by reproduction.

## 2. Candidate presentation repeats substantial synchronous work

**Confirmed code behavior**

For a live-client update, every nonempty `show` rebuilds grid state, queries client level and caret geometry, refreshes cells, forces layout to obtain fitting size, sets the window frame with display enabled, and orders it front:

- `UI/Candidate/CandidateWindow.swift:172-209,377-386`
- `UI/Candidate/CandidateView.swift:309-393,438-481,575-598,633-647`

Cells are already preallocated, but visible attributed labels, hidden-cell state, and accessibility arrays are reassigned on each refresh. Content-dependent width, row count, and the literal Space hint can also change the fitted panel size. Nonempty `show` does **not** itself hide the panel first; repeated assignment alone does not prove an intermediate blank frame.

**Best low-risk optimization candidate:** after measurement, avoid demonstrably unchanged cell writes and identical-frame updates. Consider skipping repeated ordering only after checking window stacking in real clients. Keep resolving fresh geometry and window level; do not cache them by application.

Equality/invalidation must include more than candidate strings: selection reset, layout, shortcut mapping, default Space action and reason, literal status, theme/appearance, accessibility state, and the current selection callback all matter. Identical text may still require a new action or callback.

Existing UI tests cover logical selection, labels, Space indicators, empty-result hiding, and accessibility actions. They do not establish visual continuity, redraw cost, or actual placement across displays.

## 3. Marked text supplies an explicit font and color

**Confirmed code behavior**

Inline letters, apostrophes, and nonfinal Backspace send the whole composition as a new attributed marked string:

- `Input/Controller/InputControllerKeyHandling.swift:245-260,333-344`
- `Input/Controller/InputControllerComposition.swift:124-136`
- `Input/Controller/InputController.swift:43-46`: explicit system font, system font size, and text color.

**Hypothesis:** a differently formatted editor may render the composing word in that supplied style and committed text in its document style. That could look like a font, size, or color flash. Actual rendering depends on the client and has not been reproduced here.

**Recommendation:** if the word inside the editor flashes, compare minimally styled inline marked text against the current behavior in a controlled field. Scope the experiment to inline composition. The same attributes also serve compatibility priming at `InputControllerComposition.swift:18-29`; do not globally alter VS Code, WeCom, or DingTalk's mark-then-insert handshake.

## 4. Inline predictions and UI work remain on the key-event path

**Confirmed code behavior**

Each inline letter, continuation apostrophe, or nonfinal Backspace updates marked text, fetches predictions, and presents candidates before returning from the event. For a nonempty prefix, the live predictor requests correction and completions, checks learned/ignored-word evidence, and conditionally requests guesses:

- `Input/Controller/InputControllerKeyHandling.swift:245-260,333-344`
- `Input/Controller/InputControllerPredictions.swift:7-39`
- `Prediction/SpellCheckPredictor.swift:149-217`

Variable provider, client-query, or layout cost could make rapid typing uneven. No latency measurements were taken, so none is established as the bottleneck.

**Recommendation:** use the existing fixed-name signposts to separate key handling, spell operations, geometry, and rendering. Optimize measured redundant work first. Do not copy the transparent debounce into inline mode as a quick fix: candidate visibility affects Space, Return, digits, explicit selection, and accessibility actions.

Apple offers background text checking, but that is not documented as a drop-in replacement for the current completion pipeline. Its completion handler can run in an arbitrary context. Moving current AppKit work into detached tasks is not justified by this investigation.

## 5. A delayed refresh may outlive a request to hide palettes

**Confirmed lifecycle gap; user-visible occurrence unconfirmed**

`Input/Controller/InputControllerLifecycle.swift:62-65` hides the panel without cancelling a pending transparent refresh. The delayed task at `InputControllerTransparentPrediction.swift:345-369` can still call `updatePredictions` if its generation, buffer, client, and cursor checks pass. Thus a hide request alone does not prevent that queued work from reopening the panel.

The existing hidden-window test (`Tests/Input/InputControllerEventRoutingTests.swift:460-479`) checks immediate Space behavior, not a pending transparent task.

**Recommendation:** add a deterministic regression scenario for “schedule refresh → hide palettes → release delay.” If confirmed, narrowly cancel/invalidate pending presentation on that lifecycle boundary without inserting mirrored text or changing ordinary composition/commit semantics. Do not add a global focus monitor or event tap.

## Research cross-check

Primary sources checked on 2026-12-07:

1. [Apple: marked-text replacement](https://developer.apple.com/documentation/appkit/nstextinputclient/setmarkedtext(_:selectedrange:replacementrange:)) describes replacement/selection and attributed or plain strings. [InputMethodKit's composition update](https://developer.apple.com/documentation/inputmethodkit/imkinputcontroller/updatecomposition()) likewise sends the current composition through marked text. This supports investigating update churn and styling, not removing composition updates for changed characters.
2. [Apple: window frame updates](https://developer.apple.com/documentation/appkit/nswindow/setframe(_:display:)) documents display-enabled redraw behavior; [window ordering](https://developer.apple.com/documentation/appkit/nswindow/orderfront(_:)) changes stacking without making the panel key. Repeated ordering is not evidence that SmartType steals keyboard focus.
3. [Apple: background text checking](https://developer.apple.com/documentation/appkit/nsspellchecker/requestchecking(of:range:types:options:inspelldocumentwithtag:completionhandler:)) documents background checking and arbitrary completion context. [Completions](https://developer.apple.com/documentation/appkit/nsspellchecker/completions(forpartialwordrange:in:language:inspelldocumentwithtag:)) is a separate API.
4. [Squirrel's input controller](https://github.com/rime/squirrel/blob/master/sources/SquirrelInputController.swift), current `master`, checks the previous preedit, caret, and selection before sending redundant marked text, and retains client-specific direct-commit priming. This is a useful comparison, not proof of a SmartType fix: every genuinely new letter changes the buffer, so an unchanged-preedit guard alone would not eliminate fast-typing work.

## Small-change implementation order

1. **Identify the actual symptom:** application/version, field type, and whether the document word or candidate popup flashes. Distinguish burst typing from short pauses and compare default formatting with a differently styled field.
2. **Measure without typed-text logging:** use existing Points of Interest on the installed process; separate cold-first-word from warm p50/p95/p99. Synchronous interval durations alone do not measure compositor-visible flicker. Do not run Debug test hosts concurrently with installed-app observation.
3. **Choose one fix:** redundant presentation work if that dominates; inline-only styling if document appearance is implicated; pending-hide cancellation if the lifecycle sequence reproduces. Recheck the same symptom before taking on another change.
4. **Treat debounce continuity or asynchronous inline prediction as separate, higher-risk work**, not prerequisites for these smaller fixes.

### Acceptance boundaries

Retain Smart Space freshness and visible-target matching; Return's literal/explicit-selection distinction; digit shortcuts; capitalization, punctuation, and Backspace; both candidate layouts and themes; accessibility labels/actions; fresh caret placement; and cancellation on commit, switching, and deactivation.

Verify representative native inline fields, **Edge inline**, a transparent browser, **WeCom/DingTalk priming**, **VS Code direct input**, and **native-terminal passthrough**. Routing remains based on `client.bundleIdentifier()`. Never replace unverified document ranges or insert the transparent mirror during cleanup.

No prediction-engine replacement, global event tap, Accessibility permission, source redirection, source enable/disable operation, service restart, installation, commit, or push is part of this review. The earlier sleep/unlock-to-ABC question remains separate and unconfirmed.

## Verification limits

Fresh verification consists of remote fetch/comparison, source and test inspection, the existing read-only installation diagnostic, process-path inspection, and external documentation/source research. **XCTest, live typing reproduction, Instruments measurements, and visual/accessibility acceptance were not run.** Historical passing test counts are not presented as results for this review.

## Authorized implementation follow-up — 2026-12-07

After the user requested a focused UX improvement pass, three production files were changed:

- **`InputControllerLifecycle.swift`:** `hidePalettes()` now reuses `cancelPredictions()`. A queued transparent refresh is cancelled and invalidated, so it cannot undo the hide request. The typed mirror is preserved, and the next ordinary character can request fresh predictions.
- **`CandidateWindow.swift`:** repeated hiding is now a no-op after the panel and candidate state are already cleared. Identical computed window frames are not reapplied with display enabled. Fresh geometry and window-level queries, normal ordering, and selection reset remain unchanged. A panel initializer permits recording real window operations in tests without a new window abstraction.
- **`CandidateView.swift`:** unchanged attributed labels and Space hints are not reassigned. The two symbol attachments are rebuilt with the existing theme/appearance cache rather than recreated for each candidate update, allowing equality checks to recognize unchanged marked labels. Already-hidden cells are not repeatedly cleared. Accessibility callbacks and mappings still refresh even when label text does not.

This deliberately does **not** change the prediction engine, ranking, 75 ms debounce, immediate text insertion, marked-text styling, per-app routing, keyboard actions, or stale-candidate hiding. It does not attempt to disguise old candidates as current ones. The document-word styling hypothesis and a redesigned debounce presentation remain deferred until a particular client reproduces the problem.

### Follow-up verification

- All production Swift sources passed a Swift 6 compiler type-check with a macOS 13 deployment target and an isolated temporary module cache.
- The two changed test files passed Swift syntax parsing. Six new test scenarios cover repeated window updates/hiding, changed Space indicators, refreshed accessibility actions, cancelled delayed presentation, subsequent typing, and literal fast Space.
- A small standalone AppKit API check confirmed that an unchanged attributed label, including a reused symbol attachment, compares equal. This verifies a premise of the rendering guard, **not** an end-to-end performance result.
- The equality check follows [Apple's attributed-string comparison contract](https://developer.apple.com/documentation/foundation/nsattributedstring/isequal(to:)), which compares both characters and attributes; it does not compare plain text alone.
- Whitespace checks passed. Independent source/test review found no concrete product regression.
- **Initial XCTest blocker:** `xcodebuild` reported that the selected developer directory was Command Line Tools rather than full Xcode; no Xcode application was found in the inspected locations, and that compiler could not import XCTest. Tests were not type-checked or executed at that stage, and no substitute test runner or toolchain installation was introduced.
- Real-client visual continuity, VoiceOver, and latency measurements remain unverified. Reduced redundant operations are a source-level improvement, not a claimed measured speedup or complete flicker fix.

At that stage, the installed application and Mac settings were left untouched, pending normal Xcode tests and explicit installation authorization.

### Xcode verification and authorized installation — 2026-12-07

After the user installed Xcode and explicitly requested installation:

- **Xcode 27.2 (27B52)** built the tests. The first full run found two issues in the newly added checks: the direct vertical-grid fixture needed its expanded state set, and AppKit rounded a fractional requested panel origin to a different actual origin, causing the original frame comparison to miss unchanged presentations.
- The fixture was corrected. The panel now remembers the last requested and actual frames, preserving AppKit's own rounding while detecting external window movement. The regression uses fractional caret coordinates and verifies recovery after such a move. No placement rounding policy was added or keyboard behavior changed.
- Both targeted checks passed, followed by an independent full run: **619 XCTest cases passed, zero failures or skips**. The isolated transactional installer harness also passed **11 safety cases**.
- Full-suite artifacts (`xcodebuild.log` and `SwiftType.xcresult`) were retained in an isolated local temporary directory.
- `bash scripts/install.sh` successfully built and installed Release build **`20261207055010`** at `~/Library/Input Methods/SwiftType.app`, replacing build `20261030015531`. The installed signature is valid, the executable contains `x86_64 arm64`, and the complete installed bundle matches the fresh Release output.
- Installed/Release executable SHA-256: `011fdb7581b156d9200d8f1ae9a5dd604921801d4adf52248c536e66ef2201f0`.
- The installer performed its normal registration and input-menu agent refresh. No input source was selected, enabled, or disabled programmatically. The immediate post-install diagnostic did not find a running SmartType process; select SmartType and reopen affected clients to reconnect.

AppKit constraint/layout warnings remain in the test output; the relevant layout constraints are unchanged from the source baseline. Physical typing, visual flicker, VoiceOver, and latency have not been benchmarked. After installation, the user reported smoother and more comfortable typing; this is subjective feedback rather than a quantified benchmark. At the completion of installation, the source changes and this review were still local and uncommitted.
