# TB Tool for Claude

Two things live in this folder:

- **`tbmcp`**, an MCP server (Model Context Protocol) that lets Claude work on TB Tool's files
  with the app's own engine: the same rules, the same change log. Its source is in
  `Sources/TBMCP` and `Sources/TBMCPMain`.
- **`tb-tool/SKILL.md`**, a skill that teaches Claude how the files are laid out, what the
  ideas mean, the usual order of work, and the house rules.

Connect the server first, then install the skill. Each works without the other, but they are
meant to be used together.

## The easy way: from the app

In TB Tool open **Tools** in the sidebar. Under **Claude, working on the whole client**:

1. **Where Claude may work**: choose the folder your clients' folders are in (recommended), or
   leave it at any folder.
2. **Claude (the desktop app) ▸ Connect** adds TB Tool to the Claude app's settings, keeping
   whatever else is there (the file as it was is kept beside it). Quit Claude and open it again.
3. **Claude Code ▸ Copy Command**, and paste it into Terminal.
4. **The TB Tool skill ▸ Install for Claude Code**, or **Save as ZIP…** and upload the ZIP in
   the Claude app under Customize ▸ Skills.

Nothing is changed until you press a button, and Disconnect takes it out again. Then start a
new chat, tell Claude which client folder to work in, and say what you want done.

The rest of this page is the same setup by hand, and the detail of what the server does.

## Where the server is

`./build_app.sh` puts it inside the app, in its `Helpers` folder:

```text
/Applications/TB Tool.app/Contents/Helpers/tbmcp
```

That path assumes the app is in Applications. If you keep it somewhere else, use that path in
everything below. (It is in `Helpers`, not `MacOS`, because the Mac takes a program in `MacOS`
for the app itself: there, TB Tool bounced in the Dock each time Claude started the server.
If Claude was connected by a version before this change, press **Update** in Tools, or change
`MacOS` to `Helpers` in the path by hand.) `swift build` also makes it, as `.build/debug/tbmcp`.

Claude starts the program itself and talks to it over stdin and stdout. You never run it by
hand, except to check it is there:

```bash
"/Applications/TB Tool.app/Contents/Helpers/tbmcp" --version
```

### Options

| Option | What it does |
| :- | :- |
| `--root <folder>` | Only work inside this folder. Give it once per folder. Recommended: point it at the folder that holds your clients' folders. Without it the server works on whatever path it is given. |
| `--trash-folder <folder>` | Put removed binder items in this folder in place of the Mac's Trash. For testing. |
| `--version`, `--help` | Print the version, or the options. |

## Connect it to Claude Desktop

1. In Claude Desktop open **Settings ▸ Developer ▸ Edit Config**. That opens
   `~/Library/Application Support/Claude/claude_desktop_config.json`.
2. Add `tb-tool` under `mcpServers` (keep any servers already there):

   ```json
   {
     "mcpServers": {
       "tb-tool": {
         "command": "/Applications/TB Tool.app/Contents/Helpers/tbmcp",
         "args": ["--root", "/Users/you/Clients"]
       }
     }
   }
   ```

   Change `/Users/you/Clients` to the folder your clients' folders are in, or leave `args` out
   to let the server work anywhere.
3. Quit Claude Desktop completely and open it again. The `tb_` tools appear in the tools list of
   a new chat.

If they don't appear, look at `~/Library/Logs/Claude/mcp*.log`. The server writes one line
there when it starts (`tbmcp 2.1.3 ready: 60 tools`), and nothing else unless something is
wrong.

## Connect it to Claude Code

```bash
claude mcp add --transport stdio --scope user tb-tool -- \
  "/Applications/TB Tool.app/Contents/Helpers/tbmcp" --root "/Users/you/Clients"
```

`--scope user` makes it available in every project; leave it out to add it to the current
project only. `claude mcp list` shows whether it connected, and `/mcp` inside Claude Code lists
its tools.

To share it with a project instead, put the same thing in a `.mcp.json` at the project's root:

```json
{
  "mcpServers": {
    "tb-tool": {
      "command": "/Applications/TB Tool.app/Contents/Helpers/tbmcp",
      "args": ["--root", "/Users/you/Clients"]
    }
  }
}
```

## Install the skill

**Claude Code.** Copy the folder into your skills folder (or into a project's
`.claude/skills/`):

```bash
mkdir -p ~/.claude/skills
cp -R claude/tb-tool ~/.claude/skills/
```

The file must end up at `~/.claude/skills/tb-tool/SKILL.md`. Claude loads it when a request
matches its description, or when you type `/tb-tool`.

**Claude Desktop and claude.ai.** A skill is uploaded as a ZIP with the skill's folder at its
top level:

```bash
cd claude
zip -r tb-tool.zip tb-tool/
```

In the desktop app select **Customize** in the sidebar, then **Skills**, upload `tb-tool.zip`
and turn the skill on. (The menu has moved between versions of the app; on the web it is at
claude.ai/customize/skills.)

## What Claude can do with it

60 tools, all named `tb_…`. Tools that only read are marked read-only for the client; tools
that remove or replace work are marked destructive, so the client can ask before running them.

| Area | Tools |
| :- | :- |
| Find and read | `tb_find_files`, `tb_summary`, `tb_check`, `tb_accounts`, `tb_groupings`, `tb_trial_balance`, `tb_grouping_report`, `tb_journal_entries`, `tb_account_activity`, `tb_change_log`, `tb_sign_offs`, `tb_binder_tree`, `tb_read_spreadsheet`, `tb_read_pdf`, `tb_import_preview` |
| Set up | `tb_create_file`, `tb_update_settings`, `tb_roll_forward` |
| Trial balances | `tb_import_trial_balance`, `tb_add_trial_balance`, `tb_update_trial_balance`, `tb_delete_trial_balance`, `tb_set_balances`, `tb_remove_prior_year` |
| Accounts and groupings | `tb_add_account`, `tb_update_account`, `tb_delete_accounts`, `tb_set_groupings`, `tb_add_grouping`, `tb_update_grouping`, `tb_delete_grouping`, `tb_combine_shared_codes`, `tb_import_chart`, `tb_export_chart`, `tb_import_grouping_list`, `tb_export_grouping_list` |
| Journal entries | `tb_post_entry`, `tb_update_entry`, `tb_duplicate_entry`, `tb_delete_entries`, `tb_set_next_year`, `tb_reorder_entries`, `tb_edit_references` |
| Binder | `tb_binder_add_files`, `tb_binder_make_folder`, `tb_binder_make_placeholder`, `tb_binder_rename`, `tb_binder_move`, `tb_binder_set_index`, `tb_binder_renumber`, `tb_binder_replace_file`, `tb_binder_to_placeholder`, `tb_binder_trash`, `tb_binder_make_standard_folders` |
| Sign-offs | `tb_sign_off` |
| Notes | `tb_notes`, `tb_add_note`, `tb_update_note`, `tb_delete_notes` |
| Export | `tb_export` |

Each tool describes itself and its arguments to Claude; `tools/list` is the reference.

### What it does not do

- **PDF export.** That is drawn by the app (File ▸ Export). `tb_export` writes Excel, CSV and
  JSON.
- **The app's own settings**: saved standard grouping lists, binder layouts and import layouts
  are kept in the app's settings, outside any client's folder. The server reads them (a new file
  gets your standard folders and list) but does not change them.
- **Mapping an import's columns by hand.** The server reads a source's layout automatically, as
  the app first does. Where that isn't right, Claude reads the document and hands the cells
  over as text.
- **Undo.** Each change is logged and the file is backed up, but there is no undo stack as in
  the app. Use the copy in `TB Backups`, or reverse the change.
- **Opening things on screen**: Quick Look, opening a workpaper in Excel, showing it in Finder.
- **Notes on a single report line** (a total, a heading). Those are left in the app. Claude
  reads them, and leaves its own on accounts, groupings, entries, files and trial balances.
- **The prior-year return tie-out and Group with AI.** Those are the app's own tools (Tools in
  the sidebar), run with your API key. Through this connection Claude does the same work
  directly: it reads the return with `tb_read_pdf` and posts entries with `tb_post_entry`.

## What it will and won't do to your files

- **Every change goes through the engine.** The server loads the JSON, makes the change with
  the same functions the app uses, and saves. A journal entry that doesn't balance is refused
  exactly as the app refuses it.
- **Every change is logged as Claude's.** The change log line carries your name, login and
  computer as the app records them, with the name written "Claude (MCP) for" and then your
  name, and it says what changed.
- **A backup first.** Before the first change to a file after the server starts, the file is
  copied into `TB Backups` beside it, named as the app names its backups.
- **Nothing is deleted.** What is removed from a binder goes to the Mac's Trash, from where it
  can be put back.
- **It stays where it is put.** Paths with `..` are refused. With `--root`, so is anything
  outside those folders, exports included. A roll forward only writes inside the client's
  folder, and binder tools only inside the binder. An export goes to the path Claude is given,
  never over a trial balance file, and over another file only when told to.
- **Let Claude finish before you change the same file in the app.** The app shows Claude's
  changes when you come back to it, so the file can stay open. But the app and the server each
  save the whole file, so if both change it at the same moment the last one to save wins. (The
  app keeps the version it overwrote in `TB Backups`.)
- **What Claude reads, Anthropic receives.** Balances, entries and the text of documents that
  Claude reads through these tools become part of your conversation with Claude, under the
  terms of your Claude account. The server itself sends nothing anywhere: it only answers the
  Claude program that started it.

## Checking it by hand

The server speaks newline-delimited JSON-RPC 2.0. One line in, one line out:

```bash
echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"me","version":"0"}}}' \
  | "/Applications/TB Tool.app/Contents/Helpers/tbmcp"
```

It answers MCP revisions 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05 (which begin with
`initialize`) and 2026-07-28 (which has no handshake: each request carries its protocol
version). It offers tools only: no resources, prompts or sampling.

The tests are in `Tests/TBMCPTests` and run with `swift test`. They work on copies of the
made-up Summit Storage files in a temporary folder.
