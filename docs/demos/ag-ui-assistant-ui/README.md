# AG-UI + assistant-ui: PR #64 demonstration (revision 2)

Recorded from application commit `9566da61f2e21606ad9c409e457c075384b52d22` for [PR #64](https://github.com/luisgsilva950/rails-chatbot-app/pull/64).

## Playback

[Full recording (MP4)](chat-demo.mp4)

![Animated preview](chat-demo.gif)

## What the recording demonstrates

1. Send a normal user message.
2. Receive real AG-UI text events progressively in assistant-ui.
3. Render **Wash**, **Polish**, and **Interior cleaning** through the native assistant-ui generative UI library.
4. Reload while choices are pending and restore the buttons from persisted history.
5. Click **Wash**, submit its A2UI action, and display exactly one persisted user reply.
6. Reload, return to the conversation list, and reopen the same history without restoring completed buttons.

## Capture conditions

- The actual Rails application, PostgreSQL 16, RubyLLM, AG-UI SDK, and assistant-ui ran locally.
- Gemini responses were deterministic local SSE fixtures, emitted progressively for a repeatable recording. **No live AI provider was called.** This demonstrates the interface, protocol and persistence; it does not evaluate a real model's response quality.
- The application source was unchanged. Chapter captions and a click highlight were added after screen capture and are not application UI. The tighter recording uses the unchanged application styling at 800 x 540, with the 760 px chat framed for readability.
- CSRF protection was enabled for the demonstration.
- The recording has no audio. MP4 uses H.264 and lasts approximately 27 seconds.
- [`verification.json`](verification.json) records protocol event counts and browser checks.

## Screenshots

### Pending service buttons

![Pending service buttons](01-service-buttons.png)

### Conversation restored after reload and reopening

![Restored conversation](03-restored-conversation.png)

Media lives on a documentation branch so the migration PR keeps its reviewed application commit and CI results.
