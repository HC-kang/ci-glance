# CI Glance

English | [한국어](README.ko.md)

CI Glance shows the state of GitHub Actions in the macOS menu bar. It puts the runs of all your repos in one list, tells you when something fails or recovers, and shows merged changes that never reached production. It only sends read requests to GitHub.

![Run list](docs/images/en/list.png)

## Install

You need an Apple Silicon Mac and macOS 13 or later. The app works with personal accounts and any organization on github.com. GitHub Enterprise Server is not supported. To connect, [GitHub CLI](https://cli.github.com) (`gh`) 2.40 or later is recommended: run `brew install gh`, then `gh auth login`.

1. Download `CIGlance-<version>.dmg` from the [latest release](https://github.com/HC-kang/ci-glance/releases/latest) and open it.
2. Drag CI Glance to the Applications folder.
3. Open CI Glance from the Applications folder.
4. Click the icon in the menu bar and choose an account and an organization, as described in [Connect](#connect).

The app is in English and Korean and follows your macOS language. To change it for this app only, use System Settings > General > Language & Region > Applications.

### Install from Terminal

Quit the app first if it is running. The same commands install a new version.

```bash
d="$(mktemp -d)"
gh release download --repo HC-kang/ci-glance --pattern '*.zip' --pattern SHA256SUMS --dir "$d"
(cd "$d" && shasum -a 256 -c --ignore-missing SHA256SUMS)
ditto -x -k "$d"/CIGlance-*.zip /Applications
open /Applications/CIGlance.app
```

### Verify the signature

The app is signed by `Developer ID Application: Heechan Kang (MVVNA3B434)` and notarized by Apple. The CDHash shown by these commands must match the one in the release notes. If it does not, delete the app.

```bash
spctl -a -vv /Applications/CIGlance.app
codesign -dvvv /Applications/CIGlance.app 2>&1 | grep -E '^(CDHash|TeamIdentifier)='
```

### Updates

The app looks for a new release once a day and shows it at the bottom of the list. It also sends one notification per version; click it to open the update screen. Click “Update” to download, verify and restart. You can also check in Settings > General.

![Update available](docs/images/en/update.png)

An update is installed only if its SHA-256, Developer ID signature, bundle ID, CDHash and version all match the release. Update checks do not use your token. Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## Connect

Click the menu bar icon and open Settings > Account.

![Account and organization](docs/images/en/settings.png)

1. Choose one of your `gh` accounts.
2. Choose an organization, or “my account” for your personal repos.
3. If the organization is not listed, type its name and save.

There are two ways to sign in. Switch between them under “Advanced”.

- **gh CLI (default)**: the app runs `gh auth token --user <account>` when it starts and when GitHub answers 401. The token is kept in memory only. Your active `gh` account does not change.
- **Pasted token**: for use without `gh`. The token is stored only in the macOS keychain.

| Token | Permissions |
|---|---|
| fine-grained | Read access to Actions, Metadata, Deployments and Contents |
| classic, gh | `repo`, `read:org` |

Deployments and Contents are used only for “Not in production”. You don't need them if you turn that off.

A `gh` token can also write. The app code only sends GET requests, and `scripts/check-read-only.sh` checks this in every test run.

## Read the list

The menu bar shows the count of the first state that applies, in this order: failed, not deployed, needs approval, unchecked repos, overdue, running. Point at the icon or open the list to see the others.

![Menu bar icons](docs/images/menubar.png)

Failed, not deployed and waiting runs come first. Running and queued runs follow, one line each: repo, branch, environment label, who started it and how long it has been running.

### Environments

Switch between “List” and “Environments” at the top. “Environments” is a table with repos as rows and environments as columns. Cells show the result of each GitHub Actions run as is. An environment is only a label that groups runs: the app does not judge whether anything was actually deployed there. The app remembers the view you chose.

![Runs by environment](docs/images/en/environments.png)

- If a cell has several workflows or branches, every failed, running or waiting one is shown and the rest are counted, as in “Also Success 2”. If there are none, the latest run is shown. Runs queued behind a running one are counted as “+1”.
- Repos with failures come first, then running, waiting and recent ones.
- Branches are matched to environments from GitHub Deployments. A branch that has deployed to several environments appears in each of them.
- If a repo has a workflow with a deploy job, its workflows without one (checks, analysis) are left out.
- Columns are ordered by common names such as `dev`, `qa`, `staging`, `beta`, `prod` and `live`. Unknown names go between development and staging. To choose the columns and their order, open Settings > Environments, or click the button at the top left of the table. “Edit as text” also takes names such as `beta, live` or `prod*`. Once you change it, environments that appear later show up turned off.

![Environment settings](docs/images/en/settings-environments.png)

- With four or more environments, scroll sideways. The repo names stay in place.
- The table covers the same days as the list (3 by default). A cell with no run in that time is empty.
- The table needs “Not in production” to be on, because that is what reads deployments.

### Not in production

Each repo with merged changes that are not deployed to production gets one line. Expand it to see the merged PRs, the last production deployment and, when the app can tell, why the latest commit was not deployed: the deploy job was skipped, or the run needs approval, is still running, or failed. Click that sentence to open the run. A run that skipped its deploy job is green on GitHub, so it is easy to think it went out.

![Merged changes not in production](docs/images/en/undeployed.png)

- One day after a merge, the line changes to “Waiting N days”, counts as “Overdue” in the menu bar, and sends one notification. You can change the number of days.
- If you deploy to several servers with separate jobs and the last deployment missed one, the repo is shown as “Partly deployed”. A job counts as missing only if it was deployed in the same run as the others in one of the three commits deployed before it. Only deployments made by GitHub Actions are checked.
- Changes only in paths that need no deploy (default `.github/**, docs/**, *.md`) are grouped and not counted.
- An environment you no longer use is ignored: more than 250 commits behind, with commits more than 90 days after its last deployment.
- “Mark as reviewed” takes a repo off the list until the next merge.

### Runs

Each run shows what changed, the repo and branch, and who started it and why. For a merge, the title is the PR title. Common prefixes such as `feat(api): ` and `fix: ` ([Conventional Commits](https://www.conventionalcommits.org/)) are left out; point at the row to see the full title. A merge shows both branches, such as `develop → stage`. The environment label is separate: it means the branch has deployed there before, not that this run finished a deployment.

- **Search** (⌘F) finds repos, branches, workflows, titles and states, including runs outside the list.
- **Reviewed** (⌘K) moves a failure you have seen out of the way. It comes back if a new run or attempt fails.
- **Always hide** (⇧⌘K) hides a workflow on one branch of a repo, now and for new runs. Undo with ⌘Z, or later from “Hidden” at the bottom of the list.
- **Repos, Branches and My runs** limit both the list and the notifications.

| Key | Action |
|---|---|
| ↑, ↓ | Previous or next row |
| →, ← | Expand or collapse |
| Space | Toggle expand |
| Return | Open the run on GitHub |
| ⌘F | Search |
| ⌘K | Mark as reviewed or undo |
| ⇧⌘K | Always hide |
| ⌘Z | Undo hide |

In “Environments”, use the four arrow keys to move between cells and Return to open a run. ⌘K, ⇧⌘K, ⌘Z and ⌘F work as in the list.

![Jobs and log](docs/images/en/jobs.png)

## How states are decided

- Runs with the same repo, workflow and branch form one group. The newest run decides the state of the group. PR runs are separate. A cancelled run does not replace the result before it.
- A successful run that skipped every job with `deploy` in its name is “Not deployed”. On manually deployed branches (default `main, master`) it is “Ready to deploy”. PR runs are not checked for deployment.
- The commit in production comes from GitHub Deployments: the last successful deployment to an environment that matches `prod, prod-*, production*`. It is compared with the branch it was deployed from, or with the default branch if it was deployed from a tag or another branch.
- The list never says “All runs passed” while a repo or a deployment could not be checked.
- Notifications are sent only for a failure, a recovery, an overdue production deployment, and a new version of the app. Problems that exist when the app starts are not sent. A failure notification names the first job and step that failed, when they can be read within 10 seconds.
- While GitHub reports an incident with Actions, the list shows one line about it. The app reads `www.githubstatus.com` every 5 minutes, without your token.

You can change the job names, branches, environments, paths and days in Settings > Runs and Settings > Environments.

## Rate limit

GitHub allows 5,000 requests an hour per account. The app sends conditional requests, and “not modified” answers do not count against the limit. It checks busy repos every 20 seconds, repos active in the last day every 2 minutes, and quiet ones every 10 to 30 minutes. Below 30% of the limit it slows down, and below 5% it stops until the limit resets. The list tells you when this happens.

## Known limits

- One account and one organization at a time.
- Only the 100 most recent runs of each repo.
- Repos without deployment records can't be checked for production. Settings shows how many there are.
- Branches are matched to environments from the last 100 deployments, once an hour. If you pick the environment by hand when you deploy a branch, its runs appear under every environment it has been deployed to.
- If you roll back by deploying an old image, the recorded commit can differ from the code that is running. The app trusts the record.
- Runs started without a push can appear up to 10 minutes late in a quiet repo, and up to 30 minutes late in a repo that had no runs.

## Build

You need the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/HC-kang/ci-glance.git
cd ci-glance
scripts/run-tests.sh
./build.sh
cp -R build/CIGlance.app /Applications/
```

To see the app with made-up data, without a network or your settings:

```bash
CIGLANCE_DEMO=busy CIGLANCE_WINDOW=list,settings build/CIGlance.app/Contents/MacOS/CIGlance -AppleLanguages "(en)"
```

Release and development notes are in the [Korean README](README.ko.md#개발).
