# Output shapes by target

## Chat UI
One fenced block, prose-plus-numbered-steps, self-contained. Nothing outside the block. This is the default when the surface is unknown.

## OpenAI-compatible API (llama.cpp server, llama-swap, OrcaRouter)
Emit two labelled sections, `system:` and `user:`, where `system` is stable across requests and `user` carries only variable payload. Keep JSON escaping in mind: no unescaped newlines if the caller wants raw `messages` JSON, and offer the JSON body itself when the user plans to script it.

```json
{"model": "qwen3", "temperature": 0.2, "max_tokens": 900,
 "messages": [{"role": "system", "content": "..."}, {"role": "user", "content": "..."}]}
```

## GitHub Copilot `.prompt.md`
```markdown
---
description: 'One line on what the prompt produces'
mode: 'agent'
tools: ['codebase', 'search/searchCodebase']
---
PROMPT:
<the actual instruction here>
```
Minimal tool list; instructions reference available files rather than pasting their contents.

## RikkaHub / Claude-style character or agent system prompt
Identity and standing constraints first, output contract last, zero task-specific payload — the payload arrives as the user turn. For a persona card, keep it under ~250 words; longer personas degrade on mid-size models.

## Agent skill file (what this file is)
Frontmatter `name` + `description` where the description enumerates trigger phrasing, since the router matches on it. Body is imperative and says what *not* to do as often as what to do. Supporting depth lives in `references/`, loaded on demand rather than always in context.

## Shell / CLI one-shot
Single paragraph, no tags, ends with the format contract ("print only the result line"). Stdin-fed variants should say "the input follows on stdin".
