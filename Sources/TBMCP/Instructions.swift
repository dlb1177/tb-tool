import Foundation
import TBCore

extension MCPServer {

    /// Every tool the server offers, in the order `tools/list` gives them.
    func allTools() -> [Tool] {
        readTools + setupTools + trialBalanceTools + accountTools + journalTools + binderTools + noteTools + exportTools
    }

    /// What a client is told about the server as a whole, before it has read a single tool.
    static let instructions = """
    TB Tool keeps a tax accountant's trial balance workpapers on this Mac. Each client has a folder; inside it is one folder per year, and that year's folder is the binder: numbered folders of workpapers with one trial balance JSON file at its top. These tools do what the TB Tool app does, on the same files, through the app's own engine. Start with tb_find_files on the client's folder; every other tool takes the path of a trial balance file from that list.

    One file holds several trial balances (one per property or entity) on one shared chart of accounts. Balances build up in steps: unadjusted (as imported) + adjusting entries (AJE) = adjusted; + reclassifying entries (RJE) = book; + tax-only entries (TJE) = tax. Eliminating entries (EJE) apply only when the trial balances are consolidated. Every account is assigned a grouping, which is the tax return line it reports on. A book-to-tax (M-1) difference is a tax-only entry between the income or expense account and a memo account. Put the memo account in the memo grouping (MEM), which makes it a balance sheet account and keeps it out of net income, and never put an income or expense account there. Use the memo account the file already has for that difference; number and name a new one the way the file's others are, or M-1.01 "Prepaid Rent M-1", then M-1.02. Amounts are plain decimals with debits positive and credits negative; give amounts as "1234.56", and journal lines as debit or credit.

    The usual order of work: start a year with tb_roll_forward from last year's file (or tb_create_file for a new client); bring each trial balance in with tb_import_trial_balance (tb_import_preview shows how a source will be read, tb_read_spreadsheet and tb_read_pdf show what is in a document); assign groupings with tb_set_groupings until tb_accounts with ungrouped shows none; post entries with tb_post_entry, each with references to the binder workpapers that support it; file workpapers under an index with the tb_binder tools; mark them with tb_sign_off; then tb_export. Run tb_check after every set of changes and deal with what it reports. Read the open notes with tb_notes before starting: they are what the preparer or reviewer wants dealt with. Leave your own with tb_add_note for anything the user should see in the app (a question for the client, why an entry was posted, what could not be tied out), and clear a note only when what it asks for is done.

    Every change is made by the engine, so its rules apply: an entry that doesn't balance or breaks a posting rule is refused, and the refusal says why. Each change adds a line to the file's change log under a name beginning "Claude (MCP)", and the file is copied to "TB Backups" beside it before the first change of a session. Files are never deleted: what is removed from the binder goes to the Trash. Never edit the JSON file directly, and tell the user what you changed. Renaming or moving binder items keeps journal entry references and sign-offs pointing at them, so always move workpapers with these tools rather than in the file system.
    """
}
