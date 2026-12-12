# Copilot Cowork Plugin

Microsoft 365 Copilot Cowork doesn't read a repo. It has no `AGENTS.md`,
no skill folder in your project and no MCP config file. It loads
**plugins**: a Microsoft 365 app package (`.zip`) that you upload. So
Cowork gets a build step here, not an installer step.

`build_plugin.py` packages:

- `manifest.json` from the template in this folder, with the version from
  `install.sh` and your developer URLs
- the `wiz-core` skill as `skills/wiz-core/`, with `skill-notes.md` and the
  seven shared rules from `AGENTS.md` added before its first section
- an MCP connector named `wiz` for the Remote Wiz MCP Server
- two plain generated icons (`color.png` 192x192, `outline.png` 32x32), or
  your own with `--color-icon` and `--outline-icon`

`wiz-fix-findings` isn't packaged. It scans a local working tree with
wizcli and edits code, and Cowork can't reach local files or a repo
(Microsoft's FAQ: it works with files in OneDrive and SharePoint). Use it
from Claude Code or Codex.

## Build

```bash
python3 cowork/build_plugin.py \
  --privacy-url https://contoso.example/privacy \
  --terms-url https://contoso.example/terms \
  --dry-run                                  # print the manifest and files; write nothing
python3 cowork/build_plugin.py --privacy-url ... --terms-url ...   # writes wiz-agent-skills-cowork.zip
```

Windows: `python cowork\build_plugin.py ...`. Needs Python 3.8+ only.

| Option | Meaning |
| --- | --- |
| `--privacy-url`, `--terms-url` | Required. Your organization's pages; the manifest needs both |
| `--website-url` | Developer website (default: the privacy URL) |
| `--developer-name` | Shown in Cowork, 32 characters at most (default `wiz-agent-skills`) |
| `--url URL` | Wiz MCP endpoint (default `https://mcp.app.wiz.io`). Member tenants: `https://mcp.app.wiz.io/tenant/<ID>` |
| `--oauth-reference-id ID` | Use an OAuth client you registered (see Auth below) |
| `--id GUID` | Package id. Keep the default unless your tenant already has an app with it |
| `--out FILE`, `--force` | Output path (default `wiz-agent-skills-cowork.zip`); `--force` overwrites |
| `--color-icon`, `--outline-icon` | Your own PNGs at the exact sizes |

The builder checks the package against the rules in Microsoft's docs
(manifest fields, `ASKILL-*` skill rules, connector rules, companion-file
names and limits) and writes nothing if any fails. The same input always
gives the same bytes. Hidden files and `__pycache__` in a skill folder are
skipped and listed.

## Auth

Cowork connectors take OAuth, or no auth. There's no way to send custom
headers, so the service-account mode (`Wiz-Client-Id`, `Wiz-Client-Secret`,
`Wiz-DataCenter`) can't be used here, and Microsoft says API-key auth isn't
available in Cowork yet. Each user signs in to Wiz with their own account
the first time Cowork uses the connector, and runs with their own Wiz role
and projects.

- **Default: no authorization object.** Cowork registers an OAuth client
  itself through Dynamic Client Registration. That needs the Wiz
  authorization server to publish a `registration_endpoint` and issue a
  client secret on registration. Whether Wiz does is **verify**.
- **`--oauth-reference-id ID`:** if DCR doesn't work (or you need Copilot
  Chat, which doesn't support DCR), register an OAuth client for the Wiz
  MCP Server with the Microsoft 365 Agents Toolkit, set its usage to **Any
  Microsoft 365 Organization**, and pass its registration ID. The manifest
  then uses `OAuthPluginVault`. The Wiz side of that client (authorize and
  token endpoints, scopes `read:all offline_access`, PKCE) follows Wiz's
  Gemini Enterprise setup; verify the exact values for Cowork.

No secret goes into the package either way.

## Upload

Pick one (from Microsoft's docs):

- **Just you, for testing:** in Cowork, **Plugins** > **Add** > **Upload**,
  choose the `.zip`, then **Share** > **Only you**.
- **Your organization:** a tenant admin or Copilot admin uploads it at
  **Microsoft 365 admin center** > **Manage apps** > **Upload custom app**,
  then deploys it to users or groups from **Agents**.

Users need Microsoft 365 Copilot licenses. Org-wide sharing needs admin
approval; sharing with named people doesn't. Then a user turns the plugin on
under **Cowork** > **Sources & Skills** > **Plugins** and signs in to Wiz on
first use.

Before uploading, you can also run Microsoft's own checks with the wiqd CLI
(`wiqd plugin validate --mode deep`) if you have it. That hasn't been done
for this package yet.

## Things to Know

- **Tool confirmations.** Cowork asks the user to confirm any tool call
  whose tool lacks `readOnlyHint: true` or has `destructiveHint: true`, and
  treats a tool with no annotations as destructive. Wiz's annotations are
  still unknown (verify), so expect confirmations, likely on every gateway
  `execute` call. Confirming a call doesn't change rule 3: the skill never
  calls a write tool.
- **Gateway or explicit mode.** The default endpoint lists `discover` and
  `execute`. `--url 'https://mcp.app.wiz.io/?mode=explicit'` lists every
  tool; Cowork discovers tools at runtime either way.
- **Manifest 1.29.** The template uses `manifestVersion` 1.29, as
  Microsoft's wiqd CLI does, because at 1.28 each connector needs an
  `mcpToolDescription` file, which needs the live tool list. The 1.29
  schema itself couldn't be fetched when this was written (verify).
- **Skills only, no MCP.** Cowork also picks up `SKILL.md` files a user puts
  in OneDrive at `/Documents/Cowork/skills/<name>/SKILL.md`. That path has
  no MCP connector, so wiz-core alone does nothing useful there.

## Sources

Read 2026-12-12:

- Build plugins for Copilot Cowork: https://learn.microsoft.com/en-us/microsoft-365/copilot/cowork/cowork-plugin-development
- Manage plugins for Copilot Cowork: https://learn.microsoft.com/en-us/microsoft-365/copilot/cowork/cowork-manage-plugins
- Copilot Cowork common questions: https://learn.microsoft.com/en-us/microsoft-365/copilot/cowork/cowork-faq
- Dynamic Client Registration for Microsoft 365 Copilot: https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/plugin-authentication-dynamic-client-registration
