# TB Tool

[![Tests](https://github.com/dlb1177/tb-tool/actions/workflows/tests.yml/badge.svg)](https://github.com/dlb1177/tb-tool/actions/workflows/tests.yml)

**A Mac app for the trial balance stage of a tax or accounting engagement.** Bring in the
client's trial balances in whatever shape they arrive, post your adjusting, reclassifying,
tax-only and eliminating entries, map the accounts to tax lines, keep the binder of workpapers
in order, and export finished workpapers to Excel and PDF.

Everything for one client-year lives in **one JSON file in the client's folder**, beside the
binder it describes. There is no server, no sign-in and no database.

![Five trial balances consolidated](docs/images/consolidated.png)

*Every screenshot shows a made-up client, "Summit Storage": a group of storage properties kept
on one chart of accounts.*

**[Download](https://github.com/dlb1177/tb-tool/releases/latest)** ·
**[The manual](docs/MANUAL.md)** ·
**[Five-minute start](#five-minute-start)** ·
**[Working with Claude](#claude-when-you-want-it)**

## The idea

**One file per client-year, kept with the client.** The trial balance file sits in the client's
folder for the year, and that folder is the binder. Every link from the file to a workpaper is
written from that folder, so you can move the client's folder, rename the folders above it, or
zip it and open it on another Mac, and every link, sign-off and note still finds its file.

**Several trial balances on one chart.** TB Tool is built for a group of properties, a set of
related companies, or a fund and its subsidiaries. Each trial balance is a column, and each
journal entry names the trial balance it posts to, so no property needs account numbers of its
own. A client with a single trial balance works the same way.

**Nothing is stored that can be worked out.** The file keeps each trial balance's unadjusted
balances and the journal entries. Every adjusted, final and tax-basis figure, the
consolidation, and every report is computed from those each time it is shown, so nothing can
drift out of step.

**A paper trail.** Every change is written to a change log inside the file: what changed, who
changed it, on which Mac, and when. Each line is chained to the one before, so a log edited
afterwards shows it. Workpapers are signed off as prepared, reviewed and second reviewed, with a
fingerprint of the file at that moment, so a workpaper changed after sign-off shows too.

## How a year's work goes

| | Step | In TB Tool |
|---|---|---|
| 1 | **Set up** | **New Trial Balance File**: the client, the year end, and the details for your report headings. Your standard binder folders are made beside it. |
| 2 | **Import** | One source file per trial balance: Excel, CSV, text, or cells pasted from anywhere. The layout is predicted and shown to you to confirm. |
| 3 | **Group** | Map each account to a tax or lead-schedule line (⌘G). Claude can take a first pass for you to review. |
| 4 | **Tie out** | Check that the books open where last year's return closed. Claude can read the return and propose the entries. |
| 5 | **Adjust** | Post AJEs, RJEs, TJEs and EJEs, each linked to the workpapers that support it, and watch the balances move as you type. |
| 6 | **Review** | Sign off workpapers, leave and clear notes, read the change log, clear the data check. |
| 7 | **Report** | Export the workbook, the journal and the grouping reports to Excel or PDF. |
| 8 | **Roll forward** | Make next year's file and binder, with this year's balances as the prior year and the entries you choose carried over. |

## What it does

### Trial balances and consolidation

Each trial balance runs across the same columns: **Unadjusted → AJE → Adjusted → RJE → Final
(Book) → TJE → Tax Basis**, followed by as many prior years as you want (PP1, PP2…) and the
change against last year. The **Consolidated** screen puts every trial balance side by side,
then Combined, Eliminations and Consolidated, in book or tax. Any trial balance can be laid out
under its groupings with one click.

- Select rows in any grid and rest the pointer on them to see what they add up to, in every
  column.
- Double-click an account to see every entry that touched it.
- Several clients can be open at once, each in a window of its own.

![One trial balance with its adjustment and prior-year columns](docs/images/trial-balance.png)

### Importing

Trial balances arrive as Excel workbooks, CSV and text exports, PDFs and web pages. TB Tool
reads Excel, CSV and delimited text, and cells pasted from anything you can copy out of. It
predicts the layout (the header row, which columns are numbers, names, debits, credits or
balances, which rows are headings and totals) and shows it beside the source for you to confirm
or change before anything comes in. Account numbers are optional. Tick **Remember this layout**
and the next file with the same column headings comes in the same way.

- **Replace or add**: a later file can replace a trial balance's balances or be added to them.
- **When a file names an account differently** from your chart, a review shows each one and
  lets you keep your name or take the file's, and set the grouping, with a preview.
- **Prior years** can be imported, typed in, or arrive by rolling forward.

![The import screen, with the predicted layout](docs/images/import.png)

### Journal entries

| Type | Posts to | Changes |
|---|---|---|
| **Adjusting** (AJE) | one trial balance | Adjusted, Final (Book), Tax Basis |
| **Reclassifying** (RJE) | one trial balance, or one per line | Final (Book), Tax Basis |
| **Tax-only** (TJE) | one trial balance | Tax Basis only |
| **Eliminating** (EJE) | a trial balance on each line | the consolidation's Eliminations column |

An entry is written in its own window. Find an account by typing part of its number or name.
While you type, the trial balance, the consolidation and the reports update in the main window
(put it on your other display), so you see the effect before you post. An entry that doesn't
balance, or breaks another posting rule, can't be posted, and the window says why.

- **References**: link an entry to its workpapers by typing part of an index or file name. A
  link to an Excel workbook names the tab and, if you like, the cells, and opens Excel right
  there.
- **The Journal Entries screen** shows every entry in full, as the journal report prints it.
  Drag entries into a new order and they are renumbered to match.
- **Each entry says what happens next year**: left behind, carried with its amounts, carried
  without amounts, or carried as a reversal.

| | |
|---|---|
| ![A journal entry in its own window](docs/images/entry-editor.png) **A journal entry**, with its references | ![Every journal entry in full](docs/images/journal-entries.png) **The journal**: every entry in full, drag to reorder |

### Accounts and groupings

A **grouping** is a tax line or lead-schedule line (`L01 · CASH`) that accounts roll up to.
Groupings sit in sections and can have subgroups. A list for Forms 1065 and 8825 is built in,
and you keep your own standard list for each entity type. Each file carries its own copy, so a
client's mapping never changes under it.

- **An account's type comes from its grouping** (cash is an asset), so the two can never
  disagree.
- **Select accounts and press ⌘G** to group them. Accounts with no grouping are counted in the
  sidebar and flagged by the data check.
- **Grouping reports** roll the consolidation up to groupings, with subgroups nested and net
  income at the foot, or open each grouping to its accounts.
- **Charts and grouping lists move between files**, or in and out of Excel and CSV.

![The grouping summary](docs/images/grouping-summary.png)

### The binder

The **Binder** screen is the client's folder for the year, managed without going to Finder:
numbered folders, indexed workpapers (`2000.01 Ashford TB.xlsx`), and an alert for anything
loose, unindexed or numbered twice.

- **Drop files in** from Finder, and give them an index as they arrive.
- **Drag to move or renumber.** Onto a free number a file just lands; otherwise every rename is
  shown to you first. No two items ever share an index.
- **Drop a new version onto a document** to replace it under the same name and index.
- **Placeholders** stand in for documents you are waiting for; drop the document on its
  placeholder when it comes.
- **Sign off** workpapers as prepared, reviewed and second reviewed. Each mark records who,
  when, on which Mac, and a fingerprint of the file.
- See it as **folders**, or as **one flat list** sorted any way you like; search it, or filter
  by sign-off. Press Space to preview, Return to rename.

![The binder, with index numbers, sign-offs and alerts](docs/images/binder.png)

### Notes, the change log and the data check

- **Notes on anything.** Right-click an account, a report line, a journal entry, a binder file
  or a trial balance and choose **Add Note**. Notes are written in Markdown, say who left them
  and when, and can be cleared and reopened. The **Notes** screen lists them all, with a link
  back to where each was left. A note can be set to roll forward, and arrives open next year.
- **The change log** lists every change to the file, newest first, with who, which Mac and
  when. It can be exported to Excel or PDF like any report.
- **The data check** at the foot of the sidebar is green when everything holds together.
  Otherwise it lists what doesn't: a trial balance that doesn't balance, an account that isn't
  in the chart or has no grouping, a link whose file can't be found, a workpaper changed since
  it was signed off.
- **There is no Save command**: every change is written as you make it, ⌘Z undoes any of them,
  and the file as it was is copied to a `TB Backups` folder before the first change of each
  session.

| | |
|---|---|
| ![The Notes screen](docs/images/notes.png) **Notes**, each with a link back to where it was left | ![The change log](docs/images/change-log.png) **The change log**: what, who, on which Mac, when |

### Reports and exports

Every report can be shown on screen and exported: the consolidating trial balance, the grouping
summary and detail, each trial balance (by account or by grouping), the journal, a long-format
data table for pivot tables, the chart of accounts, the workpaper sign-offs and the change log.

- **Excel** exports are formatted workbooks: your binder heading at the top of each sheet, real
  numbers, frozen headings and account columns, and shaded bands for sections, groupings and
  totals. **Export Full Workbook** writes every report as a sheet of one workbook.
- **PDF** exports have numbered pages and column titles on every page, and never split a
  journal entry across pages.
- **CSV** and **JSON** for anything else, and **Quick Export** (⌘E) for the workbook and the
  data in one step.

| | |
|---|---|
| ![The journal as a PDF](docs/images/journal-pdf.png) **The journal as a PDF**: each entry on its own | ![A grouping report in Excel](docs/images/export-shading.png) **A grouping report in Excel**, with shaded bands |

### Prior years and rolling forward

**Roll Forward** makes next year's trial balance file and, with it, next year's binder. This
year's final balances (book, tax and eliminations) become next year's PP1. The opening balances
start empty, ready for next year's import, or carry the balance sheet forward with income
closed to equity. Each journal entry goes as you marked it. Each binder file is copied without
its Finder tags, left as a placeholder, or left behind. Nothing in this year's folder changes.

![Rolling forward the trial balance and the binder](docs/images/roll-forward.png)

### Comfortable to work in

- **The account stays in sight**: the number and name columns stay put while the amounts
  scroll sideways, on screen and in Excel.
- **A Columns list** shows and hides columns in one place.
- **Zoom** in and out with ⌘+ and ⌘−; windows can be any size, and everything scrolls.
- **Every panel is a real window**: a journal entry, an account's activity, the import screen.
  Put them on another display; each remembers where you left it.
- **Help is built in**: the whole manual, searchable, in a Help window. The **?** beside each
  screen's title, and at the right of each window's title bar, opens it at the right page, and
  the search field in the Help menu finds sections of the manual as well as commands.
- Light and dark appearance, or automatic.

| | |
|---|---|
| ![Help, built in](docs/images/help.png) **The manual inside the app**, searchable | ![Frozen columns](docs/images/frozen-columns.png) **The account stays put** while the amounts scroll |

### Claude, when you want it

TB Tool works entirely without AI. Three optional features use Anthropic's Claude, and each
does nothing until you start it.

- **Group with AI.** Claude suggests a grouping for each ungrouped account, from your own list
  and the accounts you have already grouped, with any binder workbooks you tick for context. You
  review every suggestion before it is applied. Uses your own Anthropic API key.
- **Tie out to the prior-year return.** Give Claude last year's return as a PDF (and, if you
  like, the general ledger or a trial balance with beginning balances). It rolls equity forward
  from Schedule L, proposes the entries it is confident of for you to tick and post, and lists
  what is still unexplained, line by line. The same API key.
- **Claude working on the whole client.** The app comes with an MCP server and a skill for
  Claude Desktop and Claude Code. Point Claude at a client's folder and it can do what you can
  do in the app (import, group, post entries, file and index workpapers, leave notes, roll
  forward, export) through the same engine and the same rules, each change logged under
  Claude's name. Set it up from **Tools** in the sidebar, or by hand with
  [claude/README.md](claude/README.md).

| | |
|---|---|
| ![Reviewing Claude's grouping suggestions](docs/images/ai-review.png) **Group with AI**: every suggestion reviewed before it is applied | ![The tie-out to last year's return](docs/images/tie-out-review.png) **The tie-out**: proposed entries to tick and post, and what is left |

## Moving a client's folder, or sending it to another Mac

Nothing in a trial balance file depends on where the client's folder is. Journal entry links,
sign-offs, notes on binder files and roll-forward placeholders are all written from the
binder's own folder: `2000 Client Financials/2000.01 Ashford TB.xlsx` for a workpaper in the
binder, `../2025/…` for one in last year's folder beside it.

So you can move the client's folder, rename the folders above it, put it on a shared drive, or
**right-click it in Finder ▸ Compress**, send the ZIP, and unzip it on another Mac. Open the
trial balance file there and every link finds its file, and the Binder screen shows the same
binder. Keep the shape inside the client's folder as it was, and zip the whole client's folder
rather than one year if anything links across years. Files from versions before 2.1, which
kept full paths for files outside the binder, are converted when they are opened. See
[the manual](docs/MANUAL.md#moving-a-clients-folder-or-sending-it-to-another-mac).

## Getting it

**Requirements:** macOS 14 (Sonoma) or later, on Apple silicon or Intel.

### Download

Get `TB-Tool.zip` from the [latest release](https://github.com/dlb1177/tb-tool/releases/latest),
unzip it, and put `TB Tool.app` wherever you like (Applications, or a client's folder).

The app is not notarized by Apple, so macOS refuses to open it the first time. Open **System
Settings ▸ Privacy & Security**, scroll to the message about TB Tool, and click **Open
Anyway**. You only do this once.

### Or build it

With Xcode 15 or later installed (for its Swift toolchain):

```sh
git clone https://github.com/dlb1177/tb-tool.git
cd tb-tool
./build_app.sh        # runs the tests, builds a universal binary, assembles and signs TB Tool.app
```

`TB Tool.app` appears in the project folder. An app you build yourself opens without the
Privacy & Security step.

## Five-minute start

1. Open TB Tool and choose **New Trial Balance File…**. Fill in the client's name, the year end,
   and whatever binder details you want at the top of your reports, then save the file in the
   client's folder for the year. Your standard binder folders are made beside it.
2. Click **Import** and choose one file per trial balance. For each, check the column roles and
   the rows that come in, then click **Import**.
3. Open **Accounts**, select accounts, and press **⌘G** to give them a grouping. (Or, with an
   Anthropic API key saved in Settings ▸ AI, click **Group with AI…** for a first pass to
   review.)
4. Press **⌘J** for an adjusting entry. Type part of an account's number or name to find it,
   watch the trial balance change as you type, and post.
5. Open **Reports & Export** and export a report, or click **Quick Export** for the whole
   workbook.

Every change is saved to the file as you make it and written to its change log; ⌘Z undoes it.
When you want to know more about a screen, click the **?** beside its title.

## Help and documentation

- **In the app**: Help ▸ TB Tool Help (⌘?), the **?** on every screen and window, and the
  search field at the top of the Help menu.
- **[docs/MANUAL.md](docs/MANUAL.md)**: the same manual, the complete reference. Every screen,
  window, menu and shortcut, the posting rules, the file format, the command line, and
  troubleshooting. It is one Markdown file, written so that a person or an AI assistant can read
  it start to finish and know everything the tool does.
- **[claude/README.md](claude/README.md)**: setting up Claude Desktop or Claude Code to work on
  your clients' folders, and the full list of tools Claude gets.

## Your data

TB Tool keeps your data on your Mac. Three things can send it elsewhere, and each happens only
when you start it:

- **Group with AI** sends the accounts that have no grouping (number, name, balances), the
  file's grouping list, the accounts already grouped, and any binder workbooks you tick to
  Anthropic's API, under your own API key, to get suggested groupings back.
- **Tie Out to the Prior-Year Return** sends the prior-year tax return you choose (the whole
  PDF, or the pages you choose), the file's accounts, balances and journal entries, and any
  other files you choose (general ledger, trial balances, binder files) to Anthropic's API,
  under the same key.
- **The MCP server** lets Claude, in Claude Desktop or Claude Code, read and change the files
  in the folders you allow. Whatever Claude reads through it goes to Anthropic as part of your
  conversation, under your Claude account's terms. Nothing is connected until you press
  Connect in Tools or add the server yourself.

Both windows show what will go before you send it, each request is noted in the change log,
and the key is kept in the Keychain, never in a client's file. If you never use any of the
three, the app never makes a network connection. A tax return carries names, addresses and
taxpayer identification numbers: check your firm's policy, your clients' engagement terms and
the rules on disclosing tax return information that apply to you before using them. Details
are in the manual: [grouping with AI](docs/MANUAL.md#grouping-accounts-with-ai),
[the tie-out](docs/MANUAL.md#tying-out-to-the-prior-year-return) and
[Claude working on the whole client](docs/MANUAL.md#16-claude-working-on-the-whole-client).

A client's file is one JSON document that you can read in any text editor; the format is
described in [the manual](docs/MANUAL.md#18-the-json-file). Backups go in a `TB Backups` folder
beside it. Standard grouping lists, binder layouts, saved import layouts, saved filters and
window positions are kept on your Mac under `~/Library`.

The change log and the sign-offs record the name and login of whoever is using the Mac, the
Mac's name, and its hardware identifier. They stay in the client's JSON file like everything
else.

## For developers

TB Tool is a Swift package with no dependencies beyond the Swift standard library and Apple's
frameworks; the Excel reader and writer are part of the engine. `swift test` runs the tests.

| Path | What it is |
|---|---|
| `Sources/TBCore` | The engine: model, JSON store, import, posting rules, consolidation, prior years, roll forward, the binder, sign-offs and the change log, reports, exports, and the manual's reader for in-app help. No user interface. |
| `Sources/TBTool` | The Mac app (SwiftUI and AppKit). |
| `Sources/tbcli` | `tbcli`, a command-line tool over the same engine, for scripts. |
| `Sources/TBMCP`, `Sources/TBMCPMain` | `tbmcp`, the MCP server: the engine as about sixty tools for Claude, over standard input and output. |
| `claude` | The skill that teaches Claude how to use those tools, and how to set both up. |
| `Tests/TBCoreTests`, `Tests/TBMCPTests` | The tests, with made-up fixture trial balances. |
| `Resources` | The app icon and `Info.plist`. |
| `docs` | The manual and its screenshots. The app carries a copy of both for its Help window. |

The file format, the command line, and notes for scripts and AI assistants working on the files
directly are in the manual: [the JSON file](docs/MANUAL.md#18-the-json-file),
[the command line](docs/MANUAL.md#19-the-command-line),
[for AI assistants and scripts](docs/MANUAL.md#22-for-ai-assistants-and-scripts).

## License

No license has been chosen for this code yet. Until one is added, all rights are reserved.
