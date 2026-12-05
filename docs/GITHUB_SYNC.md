# GitHub project sync

OpenStudio AI can sync a small text project with an existing GitHub repository. This makes the same project files available in GitHub, where you can open them in a connected Copilot workspace, then pull reviewed changes back to OpenComputers and run them locally.

## Prepare a repository

1. Create a GitHub repository with an existing branch (for example, `main`). OpenStudio AI does not create repositories or branches.
2. For a private repository or for pushing changes, create a **fine-grained personal access token** in GitHub settings. Limit repository access to this repository and grant **Contents: Read and write**. GitHub's required Metadata read permission is granted automatically.
3. Keep the token private. OpenStudio AI stores it as plain text in `/home/.openstudio-ai/github`; anyone who can read that file can use it. The token is sent only to `api.github.com`, not included in AI prompts. Revoke it if the computer or settings file is exposed.
4. To let a Copilot coding session work on the same project, add/connect this repository in that session. After it pushes reviewed changes to the branch, use **PULL** on the OpenComputers PC to inspect and run them.

Public repositories can be pulled without a token. Private repository access and all pushes require a token. GitHub API rate limits apply.

## Sync from OpenStudio AI

1. Open a local project directory under `/home`.
2. Click **SYNC** in the top toolbar (or press **Ctrl+G**).
3. Enter the repository as `owner/name`, the existing branch, and a token. Leave the token blank to keep the saved token; enter `DELETE` to remove it.
4. Choose **PULL** to download the remote project or **PUSH** to upload local files. Enter the local project directory when prompted.
5. Review each proposed file diff. Approve only the files you want to apply or commit.

Pulls never delete local files. Pushes never delete remote files and create one GitHub commit per approved file. Files with unsaved editor changes are skipped during pushes; save them first. If GitHub reports a conflict or permission error, OpenStudio AI displays the HTTP status and message.

## Sync limits and exclusions

- The project directory must be under `/home`; `/home` itself and protected settings/credential paths are not sync targets.
- Sync supports up to 50 text files, 32 KiB per file, and 128 KiB total. To avoid incomplete directory listings, each GitHub folder must contain fewer than 100 entries; local folders are limited to 200 entries. It includes common source and text formats such as Lua, Markdown, JSON, YAML, HTML, shell, Python, C, `.gitignore`, `LICENSE`, and `Makefile`.
- Binary and unsupported file types are skipped. `.env*`, `.git`, `.ssh`, `.gnupg`, credential/secret/token-named files, private keys, and OpenStudio settings are excluded.
- Existing files are compared and shown as diffs before any local write or GitHub commit. The GitHub token is not included in AI prompts or project files.
