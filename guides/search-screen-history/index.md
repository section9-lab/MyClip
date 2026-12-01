# How to find a screen from your history on Mac

Open **Timeline** in MyClip to browse every saved capture. Narrow the grid by application, date, or trigger event, then open a capture to read its OCR text. Historical captures from older versions may still include the original image.

Timeline is a browsing and filtering view. Since **0.8.1**, keyword search lives in **Memory**, where organized Markdown notes keep the context and links from your captures. Press **Command-F** there to search those notes.

This guide covers screens already saved by MyClip. The separate **Memory** view contains the Markdown notes organized from those captures.

## 1. Start saving screens you want to find later

If you are new to MyClip, [download the Mac app](https://github.com/section9-lab/MyClip/releases/latest), move it to Applications, and finish onboarding. You need macOS 13+, Node.js 22+, and an account for your chosen organizing Agent. Grant Screen Recording and Accessibility permissions when prompted. See the [installation notes](https://myclip.vibevibe.cc/#download) if macOS blocks the first launch.

In **Settings → Screenshot** (Chinese interface: **设置 → 截图**), check the capture scope and mouse and keyboard triggers. MyClip captures the focused window by default; you can instead choose the display containing that window. Captures follow the enabled activity triggers rather than recording a continuous video.

Keep MyClip open while you work in other apps, then check **Timeline** for saved text records. New screenshots are recognized in memory and discarded; MyClip saves only the OCR text and source metadata. It cannot recover a screen from before capture started, an excluded app, or a moment when no capture was triggered.

## 2. Narrow Timeline by app, date, and trigger

Use the filters above the screenshot grid:

- **App** (**应用**): choose the app where you saw the content.
- **All Dates** (**全部日期**): choose a start and end date, then click **OK** (**确定**).
- **Trigger Event** (**触发事件**): show mouse or keyboard captures if you remember how the screen was saved.

The filters work together. For example, select Safari and set the dates to the day you read a page. Timeline shows recent matches first; when there are many results, a date range makes older captures easier to find. Use the reset control to clear the filters.

If you remember a distinctive word from the page, open the related **Memory** note instead of scanning every capture. Use the search field at the top of the Memory file tree, or press **Command-F** (the Edit menu item is **Search memories**). Memory searches note titles, aliases, linked mentions, and body text; ⌘F only works while Memory is the selected page.

## 3. Open a result and check the OCR text

Click a capture card to open its detail view. Check the app name, window title, and capture time before relying on what you find. New text-only records open directly on the OCR document; historical image records also provide a screenshot tab.

Related captures may be grouped into one card. If the detail view contains several frames, use the frame strip or previous and next controls to inspect the other captures.

You can select the OCR text or use **Copy raw text** (**复制原文**). OCR can miss small, blurred, or stylized text. For new records the original image is no longer available to check.

If the capture has linked memories, the detail view also lets you open those notes in **Memory**.

## If nothing matches

- **No screenshots in Timeline:** check capture permissions, the enabled triggers, and excluded apps in Settings. MyClip skips its own windows, the lock screen, and excluded apps.
- **A date or app filter is active:** reset the filters and retry.
- **The word is not in Memory:** try a shorter distinctive word, the window title, or the app name. Organized notes may leave out details the Agent did not consider worth keeping; open a likely Timeline capture and inspect its OCR text to see what was recognized.
- **The screen is old:** check **Settings → Storage → Source Retention** (**存储 → 来源记录保留**). OCR text and any historical original images are cleaned up together when they expire; records waiting for organization are retained. Organized memories are stored separately and may still contain the context you need.
- **You want an unsaved screen or an older video:** MyClip searches its capture library. It cannot reconstruct missing captures or replay the intervals between them.

## Ask Codex or Claude about saved work

Once your chosen Agent has organized captures into **Memory**, you can search those notes through MyClip's local MCP server. Follow the [Codex setup guide](https://myclip.vibevibe.cc/guides/codex/) or [Claude Code setup guide](https://myclip.vibevibe.cc/guides/claude-code/).

For example:

> Use MyClip to find the release checklist I reviewed yesterday. Cite the source capture times and tell me if the notes leave anything unclear.

MCP searches saved memories rather than performing a Timeline OCR search. Its three tools, `memory_recall`, `memory_search`, and `memory_get`, are read-only. A query does not capture a new screen or start organization of queued screenshots.

## Where the text and notes are stored

OCR text, source metadata, and Markdown notes are saved in your local MyClip library. OCR runs on your Mac, and new screenshot files are discarded after recognition. AI organization reads the OCR text to create Daily Markdown and may use your selected Agent's cloud service. Connected MCP clients receive retrieved notes and may receive short profile and current-focus summaries when they connect.

Review capture scope, excluded apps, and retention in Settings before leaving MyClip running. Quit the app to stop capture. See [storage and privacy](https://myclip.vibevibe.cc/#privacy) for the product overview, or [watch the demo](https://myclip.vibevibe.cc/demo/) to see the app's main views.
