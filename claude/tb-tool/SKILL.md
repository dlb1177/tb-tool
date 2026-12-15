---
name: tb-tool
description: Work on a client's trial balance workpapers in TB Tool through its MCP tools (names begin tb_). Use when asked to roll a client forward to a new year, import a client's trial balance, group accounts to tax lines, post or fix adjusting, reclassifying, tax-only or eliminating journal entries, file, index, rename or sign off binder workpapers, read or leave notes, run the data check, or export a trial balance, consolidation, journal or workbook. Also use for any question about a TB Tool trial balance JSON file or a client's year binder.
---

# TB Tool

TB Tool is a Mac app for a tax accountant's trial balance workpapers. Its MCP server gives you
the app's own engine as tools named `tb_…`. Everything below is done with those tools. If no
`tb_` tools are available, say so and stop: the server is not connected (see the repository's
`claude/README.md`).

## How the files are laid out

```text
Clients/
└── [SS1] Summit Storage, LLC/            the client's folder
    ├── 2025/                             one folder per year: that year's binder
    └── 2026/
        ├── Summit Storage, LLC 2026 Trial Balance.json     the trial balance file
        ├── TB Backups/                                     copies made before changes
        ├── 0000 Binder Notes/
        ├── 2000 Client Financials/
        │   ├── 2000.01 Ashford TB from client.xlsx
        │   └── 2000.02 (PLACEHOLDER) Bank statement - December.pdf.txt
        ├── 3000 Standard Workpapers/
        ├── 4000 Support/
        └── 5000 Permanent Files/
            └── 5010 PY Tax Returns/
```

- **One JSON file per client per year.** It holds the chart of accounts, the grouping list,
  every trial balance, the journal entries, the sign-offs and the change log.
- **The folder the JSON file is in is the binder.** The folders and files beside it are the
  workpapers. Nothing about them is stored in the JSON except journal entry references and
  sign-off marks, which record a workpaper's path inside the binder.

Start every job with `tb_find_files` on the client's folder. It lists each year's file with its
path and what is open in it. Every other tool takes that path as `file`.

## The ideas

**Several trial balances, one chart.** A file holds one trial balance per property or entity
(Ashford, Brighton, Clayton, West Clayton, Parent), all on one shared chart of accounts. An
account number means the same account in every trial balance.

**Balances build up in steps.**

| Step | What it is |
| :- | :- |
| Unadjusted | The client's balances as imported |
| + AJE (adjusting) | = **Adjusted** |
| + RJE (reclassifying) | = **Book** (final) |
| + TJE (tax-only) | = **Tax** |
| EJE (eliminating) | Applies only in the consolidation of all the trial balances |

Adjusting and tax-only entries post to a single trial balance. Reclassifying and eliminating
entries may span trial balances, with a trial balance named on each line.

**Money.** Amounts are plain decimals, debits positive and credits negative: `1500.00`,
`-1500.00`. Give journal lines as `debit` or `credit` (or a signed `amount`). No more than two
decimals. A trial balance is in balance when its Total row is `0.00`.

**Groupings are tax lines.** Every account is assigned a grouping: the line of the tax return it
reports on (code `802`, section "8825 Accounts"). A grouping can have subgroups for detail
under one line. An account takes its grouping's account type. An account with no grouping is
unfinished work.

**Index numbers.** A binder folder's name begins with its number (`2000 Client Financials`). A
file's name begins with its index: the folder's number, a point and a sequence (`2000.03`).
Tools accept either an item's path inside the binder or its index. Renaming never changes an
index, and a file's extension stays.

**Placeholders.** A placeholder is an empty stand-in that keeps a document's index and name
until the document arrives, named `2000.02 (PLACEHOLDER) Bank statement - December.pdf.txt`.
When the document comes, `tb_binder_replace_file` puts it in the placeholder's place.

**Sign-offs.** A workpaper can be marked prepared, reviewed and second reviewed. A mark records
who, when, and a fingerprint of the file, so a file changed afterwards shows as changed since.
Mark work only when the user tells you to: a sign-off says a person stands behind the
workpaper.

**The change log.** Every change adds a line: when, what was done, what changed, and who. Your
lines carry a name that begins "Claude (MCP) for" and then the user's name. The log can't be
edited through the tools, and `tb_check` reports a log that was altered outside them.

## The usual work

### Start a year

For a client that already has last year's file:

1. In last year's file, set what each journal entry does next year with `tb_set_next_year`
   (`none`, `amounts`, `blank` to carry it without amounts, or `reversal`).
2. `tb_roll_forward` with `dry_run` true, and read what it would do.
3. `tb_roll_forward` for real. It makes next year's folder beside this one, next year's file
   (this year's final balances become prior year PP1), and next year's binder: every folder,
   and each file copied, left as a placeholder, or skipped, as `binder_default` and
   `binder_choices` say. Last year's file and binder are not changed.

For a new client, `tb_create_file` in the year's folder (`…/Summit Storage, LLC/2026`). It makes
the file and the standard binder folders.

### Import the client's trial balances

1. If the client sent a file, bring it into the binder first with `tb_binder_add_files` (folder
   `2000`), so the source is a workpaper with an index.
2. `tb_import_preview` shows how the source would be read: the tab and header row chosen, what
   each column was taken as, total debits and credits, and what was skipped. Read it. If it is
   wrong, look at the source with `tb_read_spreadsheet` (or `tb_read_pdf`) and hand the right
   cells over as `text` instead.
3. `tb_import_trial_balance`, one call per trial balance, with `new_trial_balance` for a new one
   or `trial_balance` for one that is there (`mode` replace, add or add_replace). With
   `prior_year` it loads a prior year's closing balances.
4. A source the engine can't read with confidence is refused and nothing changes. Do not work
   around a refusal by typing balances in with `tb_set_balances` unless the user asks for that.

### Group the accounts

1. `tb_accounts` with `ungrouped` true lists what is left. `tb_groupings` lists the tax lines.
2. `tb_set_groupings` assigns many accounts in one call. It is all or nothing: one name that
   can't be found and nothing is assigned.
3. If last year's file or a mapping spreadsheet has the answers, `tb_import_chart` (with
   `dry_run` first) takes groupings from it by account number.
4. Go on until `tb_accounts` with `ungrouped` shows none. Tell the user which assignments were
   judgment calls.

### Post journal entries

```json
{
  "file": "/…/2026/Summit Storage, LLC 2026 Trial Balance.json",
  "type": "adjusting",
  "trial_balance": "Ashford",
  "description": "Accrue property tax",
  "lines": [
    { "account": "51200", "debit": "1500.00", "memo": "Q4 bill" },
    { "account": "23000", "credit": "1500.00" }
  ],
  "references": [ { "path": "4000.01", "note": "County bill" } ],
  "next_year": "reversal"
}
```

- The engine's posting rules decide. An entry that breaks one is not posted, and the answer
  gives the rules word for word. Fix the entry; never force it.
- Give each entry references to the workpapers that support it. A reference to an Excel
  workbook names the tab (`sheet`) and can name `cells`. References are kept relative to the
  trial balance file's folder (`../2025/…` for a file in last year's folder), so the client's
  folder can be moved or sent to another Mac without breaking them.
- `tb_update_entry` changes an entry, `tb_duplicate_entry` copies one, `tb_delete_entries`
  removes them, `tb_reorder_entries` renumbers, `tb_edit_references` adds, removes or relinks
  references.
- `tb_account_activity` shows how one account got from unadjusted to tax.

**Book-to-tax (M-1) differences.** Post a `tax-only` entry between the income or expense account
and a memo account:

```json
"type": "tax-only",
"description": "Prepaid Rent M-1",
"lines": [
  { "account": "M-1.01", "debit": "1500.00" },
  { "account": "40000", "credit": "1500.00" }
]
```

- The memo account belongs in the memo grouping (`MEM`). That makes it a balance sheet account
  (asset), so it stays out of net income and the entry changes income on the tax basis. Never put
  an income or expense account there: it would leave net income too.
- Look for the file's memo accounts first (`tb_accounts`, grouping `MEM`) and use the one that is
  there for the same difference.
- For a new one, `tb_add_account` with `grouping` `MEM`. Number it the way the file's others are;
  in a file with none, start at `M-1.01`, then `M-1.02`. Name it for the difference and end with
  "M-1": "Prepaid Rent M-1", "Guaranteed Payment M-1".
- Then check net income on both bases with `tb_summary`: book should not move, and tax should
  move by the entry.

### File workpapers

- `tb_binder_tree` lists the binder with indexes, placeholders, sign-off marks and alerts.
- `tb_binder_add_files` brings files in and numbers them. `tb_binder_make_folder` and
  `tb_binder_make_placeholder` make room for what is to come.
- `tb_binder_rename`, `tb_binder_move`, `tb_binder_set_index` and `tb_binder_renumber` put
  things in order. Journal entry references and sign-offs follow the file.
- `tb_binder_replace_file` puts a document in a placeholder's place, or a new version in an old
  file's place (the old one goes to the Trash).
- `tb_binder_trash` moves items to the Mac's Trash. Nothing is ever deleted outright.
- `tb_sign_off` marks or clears a mark, when the user directs it.

### Notes

Notes are how the preparer and reviewer talk to each other in the file, and how you talk to
them. Each is on something (an account, a grouping, a journal entry, a binder file, a trial
balance, a report line, or the file as a whole), is open or cleared, and may be set to roll
forward to next year, where it arrives open again.

1. `tb_notes` before you start. The open ones are what someone wanted dealt with.
2. `tb_add_note` for whatever the user should see in the app later: a question for the client,
   why you posted an entry, a variance you could not explain, a document still to come. Put it
   on the thing it is about, not on the file as a whole, and write it in Markdown (a `- [ ]`
   checklist for things to do).
3. `tb_update_note` with `cleared` true only when what the note asks for has been done. Don't
   clear a note because you read it. Set `roll_forward` true for anything next year's
   preparer needs.
4. `tb_delete_notes` only for a note left by mistake.

### Check, then export

1. `tb_check` after every set of changes. It lists problems (a trial balance out of balance, an
   entry that breaks a rule, a reference whose file can't be found, a workpaper changed since
   sign-off), what is still to do (ungrouped accounts, entries waiting for amounts, items
   with no index), and the open notes.
2. `tb_trial_balance` and `tb_grouping_report` to read the results.
3. `tb_export` writes a report as `.xlsx`, `.csv` or `.json` to a path you give; `what`
   `workbook` writes every report as one Excel workbook. PDF export is done in the TB Tool app,
   not here.

## House rules

1. **Run `tb_check` after changes**, and deal with what it reports or tell the user what is
   left.
2. **Never edit the JSON file directly**, and never move, rename or delete binder files with
   the shell or another file tool. Use the `tb_` tools, so the engine's rules apply, the change
   is logged, and references and sign-offs follow.
3. **Say what you changed.** After any change, tell the user plainly what was done: which
   file, which trial balance, which entries or workpapers. The tools' answers give the change
   log lines; pass on what matters.
4. **Use `dry_run` first** where a tool offers it and the change is large: rolling forward,
   importing a chart or grouping list, moving or renumbering many files.
5. **Ask before anything that removes work**: deleting entries, accounts or a trial balance,
   replacing a trial balance's balances, trashing workpapers. These tools are marked
   destructive. The file is copied to `TB Backups` before the first change of a session, and
   trashed files can be put back from the Trash, but ask anyway.
6. **Don't sign off on your own judgment.** Mark a workpaper only when the user says to.
   The same goes for clearing someone else's note: clear it when the work it asks for is done.
7. **Amounts come from documents, not from memory.** Read the source
   (`tb_read_spreadsheet`, `tb_read_pdf`) and quote where a figure came from.
8. **Stay in the client's folder.** The tools refuse paths with `..`, and when the server was
   started for particular folders, anything outside them. Don't look for another way round.

## When something is refused

A refusal comes back as an error result with the reason and usually what to do next: the
posting rule broken, the account that isn't in the chart, the tab a workbook reference needs.
Read it, fix the cause, and call again. If the same call is refused twice, stop and tell the
user what the tool said.
