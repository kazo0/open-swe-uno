---
name: repo-agent-files
description: Run a repository's own Claude Code slash commands (`.claude/commands/<name>.md`) and named agents (`.claude/agents/<name>.md`). Use when a repository skill, instruction file, or the user asks for a command such as `/review-panel`, or for a named agent, that the checkout defines.
---

# Repository commands and agents

Repositories written for Claude Code keep slash commands and named subagents as Markdown files. You have no slash commands or named subagents of your own, so run them from those files.

## A slash command

Read `.claude/commands/<name>.md` in the checkout and follow it as your instructions. Text after the command name is its arguments (`$ARGUMENTS` in the file).

## A named agent

Run it as a `task` with the general-purpose subagent. The task description is the agent file's body (everything after its frontmatter), followed by the self-contained brief the caller asks for. The subagent sees nothing else, so include the scope, the diff or files, and what is already known.

- When a command dispatches several agents in parallel, send all the `task` calls in one message.
- If frontmatter `tools` lists only read tools (`Read`, `Grep`, `Glob`, `WebFetch`, `WebSearch`), tell the subagent not to edit files, run commands that change state, commit, or push.
- Ignore `model`; the subagent runs on its configured model.

## Claude Code names

`Agent`/`Task` is `task`; `Read`, `Grep`, `Glob` are `read_file`, `grep`, `glob`; `Bash` is `execute`; `Edit`/`Write` are `edit_file`/`write_file`. When a file calls for something you do not have, such as plan mode or an MCP server missing from your tools, do the rest and say what you skipped.
