import type { ComponentType } from 'react'
import { Link } from '@tanstack/react-router'
import {
  Callout,
  Code,
  DefinitionTable,
  DocLink,
  H2,
  Kbd,
  ShortcutTable,
  Shot,
  Steps,
} from '~/components/docs/DocsKit'
import { screenshot } from '~/lib/screenshots'
import { OPEN_SOURCE } from '~/lib/sponsors'

/**
 * Single source of truth for the docs: sidebar groups, the index cards,
 * the prev/next pager and every page's <title> all read from DOCS.
 * Only write what the app's source confirms.
 */

export type DocsGroup = 'Getting started' | 'Using Graph' | 'Reference'

export interface DocPage {
  slug: string
  group: DocsGroup
  eyebrow: string
  title: string
  description: string
  Body: ComponentType
}

export const DOCS_GROUPS: readonly DocsGroup[] = ['Getting started', 'Using Graph', 'Reference']

export const DOCS_UPDATED = '2026-12-13'

const RELEASES_URL = 'https://github.com/duongductrong/Graph/releases'

/* ───────────────────────── Getting started ───────────────────────── */

function Installation() {
  return (
    <>
      <H2 id="requirements">Requirements</H2>
      <ul>
        <li>macOS 14 Sonoma or later. Liquid Glass surfaces appear on macOS 26 and later.</li>
        <li>
          A system <code>git</code>, from the Xcode Command Line Tools or Homebrew. Graph runs the
          git you already have rather than bundling its own.
        </li>
      </ul>
      <p>
        If git is missing, install the Command Line Tools from Terminal:
      </p>
      <Code>xcode-select --install</Code>

      <H2 id="install">Install in three steps</H2>
      <Steps>
        <li>
          <strong>Download</strong> the latest <code>.dmg</code> with the Download button on this site
          or from the <a href={RELEASES_URL} target="_blank" rel="noreferrer">GitHub releases</a>{' '}
          page.
        </li>
        <li>
          <strong>Drag</strong> Graph into your Applications folder.
        </li>
        <li>
          <strong>Open</strong> Graph. Builds are signed with a Developer ID and notarized by Apple,
          so macOS opens them without extra steps.
        </li>
      </Steps>

      <H2 id="updates">Updates</H2>
      <p>
        Graph updates itself in the background with Sparkle. To check right away, choose{' '}
        <strong>Graph → Check for Updates…</strong>. Every release is listed in the{' '}
        <Link to="/changelog">changelog</Link>.
      </p>

      <H2 id="build-from-source">Build from source</H2>
      <p>
        Install Xcode 26 and XcodeGen, then generate the project and build it:
      </p>
      <Code>{`git clone ${OPEN_SOURCE.repoUrl}.git
cd Graph
xcodegen generate
xcodebuild build -project Graph.xcodeproj -scheme Graph \\
  -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO`}</Code>
      <p>
        Public dependencies come from Swift Package Manager. No license service or sibling checkout
        is needed.
      </p>

      <H2 id="uninstall">Uninstall</H2>
      <Steps>
        <li>
          If you installed the <code>graph</code> command, open{' '}
          <strong>Settings → General → Command Line</strong> and click <strong>Uninstall</strong>.
        </li>
        <li>Quit Graph and move it from Applications to the Trash.</li>
      </Steps>
      <p>
        Your repositories are never touched. Graph works on them in place and keeps no copies.
      </p>
    </>
  )
}

function FirstRepository() {
  return (
    <>
      <H2 id="open">Open, clone or create</H2>
      <DefinitionTable
        head={['Command', 'What it does']}
        rows={[
          [<>Open Repository… <Kbd>⌘O</Kbd></>, 'Pick a folder that already has a git repository.'],
          [<>Clone Repository… <Kbd>⌥⌘C</Kbd></>, 'Clone a remote URL. Submodules can be cloned recursively.'],
          [<>New Repository… <Kbd>⌥⌘N</Kbd></>, 'Start a new repository in a folder.'],
          [<>Switch Repository… <Kbd>⇧⌘O</Kbd></>, 'Jump to any repository you have opened before.'],
        ]}
      />
      <p>
        From Terminal you can also run <code>graph</code> or <code>graph open</code> inside a
        repository. See <DocLink slug="command-line">Command line &amp; deep links</DocLink>.
      </p>

      <H2 id="window">Find your way around</H2>
      <p>
        Each repository gets a sidebar with four places. Press <Kbd>⌘1</Kbd> to <Kbd>⌘4</Kbd> to move
        between them:
      </p>
      <DefinitionTable
        head={['Place', 'Use it for']}
        rows={[
          [<>History <Kbd>⌘1</Kbd></>, 'The commit graph, search and commit details.'],
          [<>Changes <Kbd>⌘2</Kbd></>, 'Staging, discarding and writing commits.'],
          [<>Conflicts <Kbd>⌘3</Kbd></>, 'The three-way merge resolver, while a merge or rebase has conflicts.'],
          [<>Reflog <Kbd>⌘4</Kbd></>, 'Recovering lost commits and undoing destructive actions.'],
        ]}
      />
      <p>
        Below them the sidebar lists branches, tags, stashes, remotes, worktrees and submodules.
        Toggle it with <Kbd>⌘B</Kbd>, and toggle the inspector on the right with <Kbd>⇧⌘B</Kbd>.
      </p>

      <H2 id="tabs">Tabs</H2>
      <p>
        Every repository opens in a tab of one window. Each tab remembers its own selection, filters
        and scroll position, and pinned tabs always come back after a restart.
      </p>
      <ShortcutTable
        rows={[
          ['⌘T', 'New tab'],
          ['⇧⌘T', 'Reopen closed tab'],
          ['⌘W', 'Close tab'],
          ['⇧⌘[ / ⇧⌘]', 'Previous / next tab'],
          ['⌃Tab', 'Next tab'],
          ['⌥⌘1 … ⌥⌘9', 'Go to tab 1 to 9'],
        ]}
      />

      <H2 id="open-in">Open in your editor or terminal</H2>
      <p>
        Graph detects more than 30 installed editors and terminals, including Cursor, Visual Studio
        Code, Zed, Xcode, Sublime Text, the JetBrains IDEs, Terminal, iTerm, Ghostty, Warp and
        WezTerm. Press <Kbd>⌃`</Kbd> to open the repository in your terminal, and choose the default
        apps under <strong>Settings → General → Open In</strong>.
      </p>
    </>
  )
}

function CommandLine() {
  return (
    <>
      <H2 id="install-cli">Install the graph command</H2>
      <p>
        The <code>graph</code> command ships inside the app. Open{' '}
        <strong>Settings → General → Command Line</strong> and click <strong>Install CLI</strong>.
        Graph links it at <code>/usr/local/bin/graph</code>, or at <code>~/.local/bin/graph</code>{' '}
        when <code>/usr/local/bin</code> is not writable. If an older link points elsewhere, the
        button reads <strong>Update Link</strong>.
      </p>

      <H2 id="usage">Usage</H2>
      <Code>{`graph [path]          Open a repository in the main window (default: current directory)
graph open [path]     Same as above
graph quick [path]    Open the Quick Commit panel (default: current directory)
graph commit [path]   Alias for graph quick
graph --version       Print the version
graph --help          Show help`}</Code>
      <p>
        <code>graph quick</code> opens the panel without bringing the main window forward, so you
        can commit and go straight back to your terminal.
      </p>

      <H2 id="deep-links">Deep links</H2>
      <p>
        The same actions are available through the <code>graph://</code> URL scheme, which is handy
        for launchers, scripts and editor tasks:
      </p>
      <Code>{`graph://open?path=/Users/me/repo
graph://quick-commit
graph://quick-commit?path=/Users/me/repo
graph://quick-commit?repo=~/Developer/Graph`}</Code>
      <p>
        From a shell: <code>open "graph://quick-commit?path=$PWD"</code>.
      </p>
    </>
  )
}

/* ───────────────────────── Using Graph ───────────────────────── */

function History() {
  return (
    <>
      <Shot src={screenshot('history')} alt="The commit graph with lanes, ref badges and the commit inspector" />
      <H2 id="graph">The commit graph</H2>
      <p>
        History draws every branch as a coloured lane with ref badges for branches and tags. It is
        drawn with AppKit and CoreGraphics and scrolls at 120 Hz, even in very large repositories.
        Choose how many commits to load under <strong>Settings → Commit Graph</strong>.
      </p>
      <p>
        Right-click a branch badge to copy its name or the full commit SHA, check out the branch,
        compare it with HEAD, or run other branch actions. A remote pill such as <code>origin</code>{' '}
        opens the menu for that remote branch.
      </p>
      <p>
        Select a commit to see its details. They appear in a right panel by default, or inline under
        the commit if you pick <strong>Inline</strong> in Settings or in the View menu.
      </p>

      <H2 id="search">Search history</H2>
      <p>
        Press <Kbd>⌘F</Kbd> to search. Pick a mode for what to match:
      </p>
      <DefinitionTable
        head={['Mode', 'Searches']}
        rows={[
          ['Quick', 'Message, author and SHA.'],
          ['Message', <>Commit messages (<code>--grep</code>).</>],
          ['Code (-S)', <>Text that was added or removed (<code>-S</code>, pickaxe).</>],
          ['Regex (-G)', <>A regular expression in the diff (<code>-G</code>).</>],
          ['Author', 'Author name or email.'],
          ['Path', 'A file or folder path.'],
        ]}
      />

      <H2 id="navigate">Move around quickly</H2>
      <ShortcutTable
        rows={[
          ['⇧⌘H', 'Jump to HEAD'],
          ['⇧⌘C', 'Copy commit SHA'],
          ['⌥⌘F', 'Filter the sidebar'],
          ['⌘R', 'Refresh'],
        ]}
      />

      <H2 id="compare">Compare commits</H2>
      <p>
        <Kbd>⌘</Kbd>-click two commits to open them in the Compare window. It shows a two-dot diff or
        a three-dot diff from the merge base, across every changed file.
      </p>

      <H2 id="blame">Blame</H2>
      <p>
        In a diff, press <Kbd>⌥⌘B</Kbd> to show blame annotations in the gutter. Hover a line to see
        its commit, and follow it back to earlier commits.
      </p>
    </>
  )
}

function Changes() {
  return (
    <>
      <Shot src={screenshot('changes')} alt="The Changes view with staged and unstaged files" />
      <H2 id="stage">Stage what you mean</H2>
      <p>
        Stage, unstage or discard a whole file, a single hunk or individual lines. The controls
        appear on hover and never shift the layout, so your place in the diff stays put. Unstaged
        files can also be discarded or deleted straight from the change list.
      </p>
      <ShortcutTable
        rows={[
          ['⇧⌘A', 'Stage all'],
          ['⇧⌘U', 'Unstage all'],
        ]}
      />

      <H2 id="commit">Write the commit</H2>
      <ShortcutTable
        rows={[
          ['⌘K', 'Focus the commit message'],
          ['⇧⌘G', 'Write the message with your AI tool'],
          ['⌥⌘A', 'Toggle amend'],
          ['⌘↩', 'Commit'],
          ['⇧⌘↩', 'Commit and push'],
        ]}
      />
      <p>
        AI messages come from a command-line tool you already use. See{' '}
        <DocLink slug="ai-commit-messages">AI commit messages</DocLink>.
      </p>

      <H2 id="stash">Stash</H2>
      <ShortcutTable
        rows={[
          ['⇧⌘S', 'Stash changes… (with a message, staged only or selected files)'],
          ['⌃⇧⌘S', 'Quick stash'],
          ['⌥⇧⌘S', 'Pop latest stash'],
        ]}
      />

      <H2 id="undo">Undo</H2>
      <p>
        <Kbd>⌥⌘Z</Kbd> undoes the last commit and keeps its changes. <Kbd>⌥⇧⌘Z</Kbd> undoes the last
        git action Graph performed, such as a reset, rebase, branch deletion or stash drop. More on
        this in <DocLink slug="reflog-recovery">Reflog &amp; recovery</DocLink>.
      </p>
    </>
  )
}

function Diffs() {
  return (
    <>
      <Shot src={screenshot('diff-window')} alt="A side-by-side diff with word-level highlights" />
      <H2 id="layouts">Three layouts</H2>
      <p>
        Read any diff side by side, in blocks, or unified. Word-level highlights show exactly what
        changed in a line, and connector ribbons tie the two sides together. Syntax highlighting
        covers Swift, Python, TypeScript and JavaScript.
      </p>
      <p>
        Open a file in its own diff window to get layout shortcuts:
      </p>
      <ShortcutTable
        rows={[
          ['⌘1', 'Side by side'],
          ['⌘2', 'Blocks'],
          ['⌘3', 'Unified'],
        ]}
      />
      <Callout title="Same keys, different place">
        In a diff window, <Kbd>⌘1</Kbd> to <Kbd>⌘3</Kbd> switch the layout. In the main window they
        switch between History, Changes and Conflicts.
      </Callout>
      <p>
        Pick the starting layout and code options under <strong>Settings → Diff</strong>. The buttons
        under a diff change only that one.
      </p>

      <H2 id="reading">Reading tools</H2>
      <p>These work in any diff:</p>
      <ShortcutTable
        rows={[
          ['⌘F', 'Find in diff'],
          ['⌘G / ⇧⌘G', 'Next / previous match'],
          ['⌥↓ / ⌥↑', 'Next / previous change'],
          ['⌥⌘I', 'Ignore whitespace'],
          ['⌥⌘W', 'Wrap lines'],
          ['⌥⌘B', 'Blame annotations'],
        ]}
      />
      <p>And these in a diff window:</p>
      <ShortcutTable
        rows={[
          ['⌘I', 'Comparison info'],
          ['⇧⌘B', 'File history'],
          ['⌥⌘F', 'Filter file history'],
        ]}
      />

      <H2 id="binary">Images and binary files</H2>
      <p>
        Images, SVGs and other binary files get a visual comparison with four modes:{' '}
        <strong>2-Up</strong>, <strong>Swipe</strong>, <strong>Onion Skin</strong> and{' '}
        <strong>Pixel Difference</strong>.
      </p>

      <H2 id="size">Text size</H2>
      <p>
        <Kbd>⌘+</Kbd> and <Kbd>⌘−</Kbd> zoom the code in diffs and merges, and <Kbd>⌘0</Kbd> resets
        it. <Kbd>⌥⌘+</Kbd>, <Kbd>⌥⌘−</Kbd> and <Kbd>⌥⌘0</Kbd> do the same for the interface. The code
        font, weight and line height live under <strong>Settings → Appearance</strong>.
      </p>
    </>
  )
}

function MergeRebase() {
  return (
    <>
      <Shot src={screenshot('merge')} alt="The three-way merge resolver with A, Result and B columns" />
      <H2 id="resolve">Resolve conflicts</H2>
      <p>
        When a merge or rebase stops on conflicts, open <strong>Conflicts</strong> (<Kbd>⌘3</Kbd>).
        Each conflict shows your side, <strong>A</strong> (current HEAD), the live{' '}
        <strong>Result</strong>, and the incoming side, <strong>B</strong>, with the merge base
        available for comparison.
      </p>
      <ShortcutTable
        rows={[
          ['⌥⌘↓ / ⌥⌘↑', 'Next / previous conflict'],
          ['⌃1', 'Take A (ours)'],
          ['⌃2', 'Take B (theirs)'],
          ['⌃3', 'Take A, then B'],
          ['⌃4', 'Take B, then A'],
          ['⌃0', 'Mark the conflict unresolved again'],
          ['⌃⌥1', 'Take A for every remaining conflict'],
          ['⌃⌥2', 'Take B for every remaining conflict'],
          ['⌘E', 'Edit the result as plain text'],
          ['⌘↩', 'Mark as resolved (writes and stages the file)'],
        ]}
      />

      <H2 id="interactive-rebase">Interactive rebase</H2>
      <p>
        Start an interactive rebase from a commit and set each commit to <code>pick</code>,{' '}
        <code>reword</code>, <code>squash</code>, <code>fixup</code> or <code>drop</code> in a visual
        sheet before Graph runs it.
      </p>

      <H2 id="pull">How pull behaves</H2>
      <p>
        Choose what the Pull button does under <strong>Settings → Git</strong>:
      </p>
      <DefinitionTable
        head={['Option', 'Runs']}
        rows={[
          ['Merge', <code key="m">git pull --no-rebase</code>],
          ['Rebase', <code key="r">git pull --rebase</code>],
          ['Fast-forward only', <code key="f">git pull --ff-only</code>],
        ]}
      />
    </>
  )
}

function Remotes() {
  return (
    <>
      <H2 id="sync">Fetch, pull and push</H2>
      <ShortcutTable
        rows={[
          ['⇧⌘F', 'Fetch all'],
          ['⇧⌘L', 'Pull'],
          ['⇧⌘P', 'Push'],
          ['⌘.', 'Stop a fetch, pull or push'],
        ]}
      />
      <p>
        <strong>Force Push (with Lease)…</strong> is in the same menu and always asks first.
      </p>

      <H2 id="auto-fetch">Background auto-fetch</H2>
      <p>
        Graph checks open repositories for remote updates every 15 minutes by default, one tab at a
        time, and keeps ahead and behind counts current. It never prompts for credentials while doing
        so. Set the interval to 5, 15 or 30 minutes, or turn it off, under{' '}
        <strong>Settings → Git</strong>.
      </p>
      <p>
        The same pane can tidy up remote branches that were deleted on the server (your local
        branches are never touched) and send notifications for new upstream commits or remote
        operations that take 5 seconds or longer while Graph is in the background.
      </p>

      <H2 id="worktrees">Worktrees</H2>
      <p>
        Linked worktrees appear in the sidebar under <strong>Worktrees</strong>, where you can create,
        open and remove them. The main worktree is listed only once linked ones exist.
      </p>

      <H2 id="submodules">Submodules</H2>
      <p>
        Graph discovers direct and nested submodules, lists them in the sidebar, and opens any of
        them in its own tab. Add, edit, update and sync them from there, and see submodule pointer
        changes as comparison cards in diffs.
      </p>
    </>
  )
}

function Reflog() {
  return (
    <>
      <H2 id="reflog">The reflog view</H2>
      <p>
        Open <strong>Reflog</strong> with <Kbd>⌘4</Kbd>. It pages through entries 500 at a time,
        filters by action, and points out dangling and unreachable commits so you can bring them back.
        Deleted branches can be restored from here too.
      </p>

      <H2 id="undo">Undo destructive actions</H2>
      <p>
        Graph keeps a record of the risky git actions it runs. Press <Kbd>⌥⇧⌘Z</Kbd>, or use the
        menu item, which names the action it will undo. It covers:
      </p>
      <ul>
        <li>resets</li>
        <li>rebases</li>
        <li>branch deletions</li>
        <li>dropped stashes</li>
      </ul>
      <p>
        To undo only your most recent commit and keep its changes, use <Kbd>⌥⌘Z</Kbd>.
      </p>
    </>
  )
}

function QuickCommit() {
  return (
    <>
      <H2 id="what">Commit from anywhere</H2>
      <p>
        Quick Commit is a floating panel for reviewing changes and committing without opening the main
        window. With <strong>Close panel after committing</strong> on, focus goes straight back to the
        app you were using.
      </p>

      <H2 id="open">Ways to open it</H2>
      <ul>
        <li>
          The global shortcut <Kbd>⌃⌥⌘K</Kbd>. Change or turn it off under{' '}
          <strong>Settings → Quick Commit</strong>.
        </li>
        <li>The Graph item in the menu bar.</li>
        <li>
          <code>graph quick</code> (or <code>graph commit</code>) in Terminal.
        </li>
        <li>
          The <code>graph://quick-commit</code> deep link.
        </li>
      </ul>
      <Callout tone="tip" title="Always ready">
        Turn on <strong>Launch at login</strong> and <strong>Show Graph in Menu Bar</strong> in{' '}
        <strong>Settings → General</strong> so the shortcut works from the moment you log in.
      </Callout>

      <H2 id="shortcuts">Inside the panel</H2>
      <ShortcutTable
        rows={[
          ['⇧⌘G', 'Write the message with your AI tool'],
          ['⇧⌘S', 'Split changes into separate commits with AI'],
          ['⌘R', 'Refresh status'],
          ['⌘O', 'Open in Graph'],
          ['⌘↩', 'Commit'],
          ['⇧⌘↩', 'Commit and push'],
        ]}
      />

      <H2 id="options">Options</H2>
      <DefinitionTable
        head={['Setting', 'Effect']}
        rows={[
          ['Auto-generate AI commit message on open', 'Starts writing a message as soon as the panel opens.'],
          ['Show AI change summary & split suggestions', 'Adds a one or two line overview and suggests commit groups when the changes cover several tasks.'],
          ['Close panel after committing', 'Hands focus straight back to the app you came from.'],
        ]}
      />
      <p>
        If the shortcut does not register, another app is probably using it. Pick a different
        combination; it needs at least one of <Kbd>⌘</Kbd>, <Kbd>⌥</Kbd> or <Kbd>⌃</Kbd>.
      </p>
    </>
  )
}

function AICommitMessages() {
  return (
    <>
      <Shot src={screenshot('settings-ai')} alt="Settings → AI with the commit message writer options" />
      <H2 id="how">How it works</H2>
      <p>
        Graph has no AI service of its own. When you ask for a message (<Kbd>⇧⌘G</Kbd>), it hands
        your changes to a command-line tool already installed on your Mac and uses what it prints.
        There is no extra subscription and no Graph server in between.
      </p>

      <H2 id="providers">Supported tools</H2>
      <p>
        Choose one under <strong>Settings → AI</strong>. Graph shows whether it found the tool in
        your login shell.
      </p>
      <DefinitionTable
        head={['Tool', 'Command Graph looks for']}
        rows={[
          ['OpenCode', <code key="o">opencode</code>],
          ['Claude Code', <code key="c">claude</code>],
          ['Codex', <code key="x">codex</code>],
          ['Gemini CLI', <code key="g">gemini</code>],
          ['Custom', 'Any command you write'],
        ]}
      />

      <H2 id="custom">Custom command</H2>
      <p>
        A custom command runs in your login shell inside the repository and receives the changes on
        standard input. It should print only the message.
      </p>
      <Code>{'mytool --model {model} -p {prompt}'}</Code>
      <ul>
        <li>
          <code>{'{prompt}'}</code> is replaced by the instruction, and <code>{'{model}'}</code> by the
          model you set.
        </li>
        <li>
          The same values are available as <code>$GRAPH_PROMPT</code> and <code>$GRAPH_MODEL</code>.
        </li>
      </ul>

      <H2 id="style">Writing style</H2>
      <p>
        Add standing instructions, such as a commit convention or language, under{' '}
        <strong>Writing Style</strong>. Quick-add chips fill in common choices.
      </p>

      <Callout tone="warning" title="Where your changes go">
        The tool you pick receives your changes and may send them to its own online service. Graph
        itself sends nothing.
      </Callout>
    </>
  )
}

/* ───────────────────────── Reference ───────────────────────── */

function Shortcuts() {
  return (
    <>
      <p>
        Some keys do different things depending on where you are, so the tables are grouped by
        context. Every command is also in the menu bar.
      </p>
      <H2 id="app">App and tabs</H2>
      <ShortcutTable
        rows={[
          ['⌘,', 'Settings'],
          ['⌘O', 'Open repository'],
          ['⌥⌘C', 'Clone repository'],
          ['⌥⌘N', 'New repository'],
          ['⇧⌘O', 'Switch repository'],
          ['⌘T', 'New tab'],
          ['⇧⌘T', 'Reopen closed tab'],
          ['⌘W', 'Close tab'],
          ['⇧⌘W', 'Close window'],
          ['⇧⌘[ / ⇧⌘]', 'Previous / next tab'],
          ['⌥⌘1 … ⌥⌘9', 'Go to tab'],
          ['⌃⌥⌘K', 'Quick Commit (global, anywhere)'],
        ]}
      />
      <H2 id="view">View</H2>
      <ShortcutTable
        rows={[
          ['⌘1 … ⌘4', 'History, Changes, Conflicts, Reflog'],
          ['⌘B', 'Toggle sidebar'],
          ['⇧⌘B', 'Toggle inspector'],
          ['⌘F', 'Find'],
          ['⌥⌘F', 'Filter sidebar'],
          ['⌘+ / ⌘− / ⌘0', 'Code size'],
          ['⌥⌘+ / ⌥⌘− / ⌥⌘0', 'Interface size'],
        ]}
      />
      <H2 id="repository">Repository</H2>
      <ShortcutTable
        rows={[
          ['⌘R', 'Refresh'],
          ['⇧⌘F', 'Fetch all'],
          ['⇧⌘L', 'Pull'],
          ['⇧⌘P', 'Push'],
          ['⌘.', 'Stop fetch, pull or push'],
          ['⌘N', 'New branch'],
          ['⇧⌘S', 'Stash changes'],
          ['⌃⇧⌘S', 'Quick stash'],
          ['⌥⇧⌘S', 'Pop latest stash'],
          ['⇧⌘A', 'Stage all'],
          ['⇧⌘U', 'Unstage all'],
          ['⌘K', 'Focus commit message'],
          ['⌥⌘A', 'Toggle amend'],
          ['⇧⌘G', 'Write message with AI'],
          ['⌘↩', 'Commit'],
          ['⇧⌘↩', 'Commit and push'],
          ['⌥⌘Z', 'Undo last commit'],
          ['⌥⇧⌘Z', 'Undo last git action'],
          ['⇧⌘H', 'Jump to HEAD'],
          ['⇧⌘C', 'Copy commit SHA'],
          ['⌃`', 'Open in terminal'],
        ]}
      />
      <H2 id="diff">In any diff</H2>
      <ShortcutTable
        rows={[
          ['⌘F', 'Find in diff'],
          ['⌘G / ⇧⌘G', 'Next / previous match'],
          ['⌥↓ / ⌥↑', 'Next / previous change'],
          ['⌥⌘I', 'Ignore whitespace'],
          ['⌥⌘W', 'Wrap lines'],
          ['⌥⌘B', 'Blame annotations'],
        ]}
      />
      <H2 id="diff-window">In a diff window</H2>
      <ShortcutTable
        rows={[
          ['⌘1 / ⌘2 / ⌘3', 'Side by side, Blocks, Unified'],
          ['⌘I', 'Comparison info'],
          ['⇧⌘B', 'File history'],
          ['⌥⌘F', 'Filter file history'],
        ]}
      />
      <H2 id="merge">Resolving conflicts</H2>
      <ShortcutTable
        rows={[
          ['⌥⌘↓ / ⌥⌘↑', 'Next / previous conflict'],
          ['⌃1 / ⌃2', 'Take A / take B'],
          ['⌃3 / ⌃4', 'A then B / B then A'],
          ['⌃0', 'Mark unresolved'],
          ['⌃⌥1 / ⌃⌥2', 'Take A / B for the rest'],
          ['⌘E', 'Edit result'],
          ['⌘↩', 'Mark as resolved'],
        ]}
      />
      <H2 id="quick-commit">Quick Commit panel</H2>
      <ShortcutTable
        rows={[
          ['⇧⌘G', 'Write message with AI'],
          ['⇧⌘S', 'Split into commits with AI'],
          ['⌘R', 'Refresh status'],
          ['⌘O', 'Open in Graph'],
          ['⌘↩', 'Commit'],
          ['⇧⌘↩', 'Commit and push'],
        ]}
      />
    </>
  )
}

function SettingsRef() {
  return (
    <>
      <p>
        Open Settings with <Kbd>⌘,</Kbd>. Most panes have a button to restore their defaults.
      </p>
      <DefinitionTable
        head={['Pane', 'What you can change']}
        rows={[
          ['General', 'Launch at login, the menu bar item, reopening tabs at launch, always showing the tab bar, default editor and terminal (Open In), the graph command, and author profile pictures.'],
          ['Appearance', 'Theme, interface size, and the code font, size, weight, line height and tab width.'],
          ['Commit Graph', 'Whether commit details open in a right panel or inline, and how many commits to load.'],
          ['Diff', 'The layout and code options a new diff starts with.'],
          ['Git', 'What Pull does (merge, rebase or fast-forward only), pruning deleted remote branches, background auto-fetch, and notifications.'],
          ['Quick Commit', 'The global shortcut and the panel’s AI and close-after-commit options.'],
          ['AI', 'Which command-line tool writes commit messages, its model, and your writing style.'],
          ['Accounts', 'The GitHub, HTTPS and SSH sign-ins git already uses on this Mac.'],
          ['About', 'Version, update channel and licenses.'],
        ]}
      />
    </>
  )
}

function Accounts() {
  return (
    <>
      <H2 id="model">Graph uses your git setup</H2>
      <p>
        Graph keeps no passwords or tokens of its own. It runs your system <code>git</code>, so your
        SSH config, signing keys, hooks and credential helpers work as they already do.{' '}
        <strong>Settings → Accounts</strong> shows what git and SSH use on this Mac.
      </p>

      <H2 id="github">GitHub</H2>
      <p>
        Accounts signed in with GitHub’s <code>gh</code> tool are listed here. You only need{' '}
        <code>gh</code> to manage GitHub accounts from this pane.
      </p>
      <Code>gh auth login</Code>

      <H2 id="https">HTTPS remotes</H2>
      <p>
        For remotes that start with <code>https://</code>, a git credential helper remembers your
        password or token. To use the macOS Keychain:
      </p>
      <Code>git config --global credential.helper osxkeychain</Code>
      <p>
        With <code>credential.useHttpPath</code> on, sign-ins are kept per repository where the helper
        supports it.
      </p>

      <H2 id="ssh">SSH keys</H2>
      <p>
        For remotes such as <code>git@github.com:…</code>, the SSH agent holds unlocked keys so you
        are not asked for a passphrase every time. The pane lists the keys in <code>~/.ssh</code> and
        whether the agent is running.
      </p>

      <H2 id="per-repo">Per repository</H2>
      <p>
        To use a specific account or key for one repository, right-click its remote in the sidebar and
        choose <strong>HTTPS Account…</strong> or <strong>SSH Key…</strong>.
      </p>

      <H2 id="prompts">Passphrase and token prompts</H2>
      <p>
        When git needs a passphrase or token, the bundled <code>graph-askpass</code> helper asks for
        it in a native prompt inside Graph, so remote operations never hang waiting on a terminal.
      </p>
    </>
  )
}

function Privacy() {
  return (
    <>
      <H2 id="summary">In short</H2>
      <ul>
        <li>No account, no analytics, no telemetry.</li>
        <li>Git commands, diffing and syntax highlighting all run on your Mac.</li>
        <li>Graph is open source under the BSD 3-Clause License, so you can read exactly what it does.</li>
      </ul>

      <H2 id="network">When Graph uses the network</H2>
      <DefinitionTable
        head={['Activity', 'What is sent, and to whom']}
        rows={[
          ['Fetch, pull, push and background auto-fetch', 'Your git talks to your remotes, as it would from Terminal.'],
          ['Update checks', 'Sparkle checks the release feed on GitHub for new versions.'],
          ['Author profile pictures', 'On by default. Asks GitHub (through gh, if installed) and Gravatar, sending the repository name, commit IDs and hashed author emails. Turn off “Show author profile pictures” in Settings → General to show initials and send nothing.'],
          ['AI commit messages', 'Only when you ask. Your changes go to the command-line tool you chose, which may send them to its own online service.'],
        ]}
      />

      <H2 id="credentials">Credentials</H2>
      <p>
        Graph stores no passwords or tokens. They stay with git’s credential helpers and the SSH agent.
        See <DocLink slug="accounts">Accounts &amp; authentication</DocLink>.
      </p>
    </>
  )
}

function Troubleshooting() {
  return (
    <>
      <H2 id="git-missing">Graph can’t find git</H2>
      <p>
        Install the Xcode Command Line Tools with <code>xcode-select --install</code>, or install git
        with Homebrew, then reopen Graph.
      </p>

      <H2 id="ai-not-found">“… wasn’t found” when writing a message</H2>
      <p>
        Graph runs the AI tool through your login shell. Make sure the command works in a new
        Terminal window, or pick another tool in <strong>Settings → AI</strong>. For a custom command,
        check that it prints only the message.
      </p>

      <H2 id="hotkey">The Quick Commit shortcut does nothing</H2>
      <p>
        Settings shows “Couldn’t register …” when another app already owns the combination. Record a
        different one under <strong>Settings → Quick Commit</strong>.
      </p>

      <H2 id="cli">The graph command isn’t found</H2>
      <p>
        Install it from <strong>Settings → General → Command Line</strong>. If Graph linked it in{' '}
        <code>~/.local/bin</code>, make sure that folder is on your <code>PATH</code>.
      </p>

      <H2 id="auth">A push or pull asks for credentials every time</H2>
      <p>
        Set up a credential helper for HTTPS remotes or load your key into the SSH agent. Settings →
        Accounts has copyable commands for both. Background auto-fetch never prompts, so a repository
        that needs a password will only update when you fetch yourself.
      </p>

      <H2 id="stuck">A remote operation hangs</H2>
      <p>
        Press <Kbd>⌘.</Kbd> to stop a fetch, pull or push.
      </p>

      <H2 id="report">Still stuck?</H2>
      <p>
        Open an issue on{' '}
        <a href={OPEN_SOURCE.issuesUrl} target="_blank" rel="noreferrer">
          GitHub
        </a>{' '}
        with your Graph and macOS versions (Settings → About) and the steps to reproduce.
      </p>
    </>
  )
}

/* ───────────────────────── Registry ───────────────────────── */

export const DOCS: readonly DocPage[] = [
  {
    slug: 'installation',
    group: 'Getting started',
    eyebrow: 'Setup',
    title: 'Install & update',
    description: 'Requirements, installing the signed DMG, automatic updates, building from source and uninstalling.',
    Body: Installation,
  },
  {
    slug: 'first-repository',
    group: 'Getting started',
    eyebrow: 'Welcome',
    title: 'Your first repository',
    description: 'Open, clone or create a repository, find your way around the window, and work with tabs.',
    Body: FirstRepository,
  },
  {
    slug: 'command-line',
    group: 'Getting started',
    eyebrow: 'Automation',
    title: 'Command line & deep links',
    description: 'Install the bundled graph command and open repositories or Quick Commit from Terminal and graph:// links.',
    Body: CommandLine,
  },
  {
    slug: 'history',
    group: 'Using Graph',
    eyebrow: 'Explore',
    title: 'History & search',
    description: 'The 120 Hz commit graph, commit details, six search modes, comparing commits and blame.',
    Body: History,
  },
  {
    slug: 'changes',
    group: 'Using Graph',
    eyebrow: 'Workflow',
    title: 'Changes & committing',
    description: 'Stage by file, hunk or line, write and amend commits, stash, and undo.',
    Body: Changes,
  },
  {
    slug: 'diffs',
    group: 'Using Graph',
    eyebrow: 'Review',
    title: 'Diffs & compare',
    description: 'Side by side, Blocks and Unified layouts, reading tools, image diffs and text size.',
    Body: Diffs,
  },
  {
    slug: 'merge-rebase',
    group: 'Using Graph',
    eyebrow: 'Workflow',
    title: 'Merge & rebase',
    description: 'Resolve conflicts in the three-way resolver, run an interactive rebase, and choose how pull behaves.',
    Body: MergeRebase,
  },
  {
    slug: 'remotes',
    group: 'Using Graph',
    eyebrow: 'Sync',
    title: 'Remotes, worktrees & submodules',
    description: 'Fetch, pull and push, background auto-fetch, notifications, worktrees and submodules.',
    Body: Remotes,
  },
  {
    slug: 'reflog-recovery',
    group: 'Using Graph',
    eyebrow: 'Safety net',
    title: 'Reflog & recovery',
    description: 'Find lost commits, restore deleted branches, and undo resets, rebases and dropped stashes.',
    Body: Reflog,
  },
  {
    slug: 'quick-commit',
    group: 'Using Graph',
    eyebrow: 'Anywhere',
    title: 'Quick Commit & menu bar',
    description: 'A floating panel to review and commit from any app, opened by shortcut, menu bar or Terminal.',
    Body: QuickCommit,
  },
  {
    slug: 'ai-commit-messages',
    group: 'Using Graph',
    eyebrow: 'Local AI',
    title: 'AI commit messages',
    description: 'Use Claude Code, Codex, Gemini CLI, OpenCode or your own command to write commit messages.',
    Body: AICommitMessages,
  },
  {
    slug: 'keyboard-shortcuts',
    group: 'Reference',
    eyebrow: 'Power tools',
    title: 'Keyboard shortcuts',
    description: 'Every shortcut, grouped by where it works.',
    Body: Shortcuts,
  },
  {
    slug: 'settings',
    group: 'Reference',
    eyebrow: 'Preferences',
    title: 'Settings',
    description: 'What each Settings pane controls.',
    Body: SettingsRef,
  },
  {
    slug: 'accounts',
    group: 'Reference',
    eyebrow: 'Sign-in',
    title: 'Accounts & authentication',
    description: 'How Graph uses gh, credential helpers and SSH keys, and how to set them per repository.',
    Body: Accounts,
  },
  {
    slug: 'privacy',
    group: 'Reference',
    eyebrow: 'Yours, always',
    title: 'Privacy',
    description: 'What stays on your Mac, and exactly when Graph uses the network.',
    Body: Privacy,
  },
  {
    slug: 'troubleshooting',
    group: 'Reference',
    eyebrow: 'Quick fixes',
    title: 'Troubleshooting',
    description: 'Fixes for missing git, AI tools, shortcuts, the graph command and credential prompts.',
    Body: Troubleshooting,
  },
]

export function getDoc(slug: string): DocPage | undefined {
  return DOCS.find((d) => d.slug === slug)
}
