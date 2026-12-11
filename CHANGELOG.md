# Changelog

## 0.4.2, 2026-12-11

- Detect installed OneDrive clients before downloading an installer or checking its signature. Keep existing clients and their normal automatic updater; manual sign-in is not required to finish setup.
- Show installer download, signature-check and execution phases; add a 300-second web request timeout.
- Verify that existing-client and repeated runs perform no OneDrive download or installation.

## 0.4.1, 2026-12-11

- Disable automatic Server Manager launch at sign-in using the documented DoNotOpenAtLogon policy. Server Manager remains available manually. No Server Tools menu is added.

## 0.4.0, 2026-12-10

- Include File Explorer explicitly in the replacement taskbar layout alongside Chrome so it is not removed after sign-in.
- Save Windows Activate.txt on the current user Desktop with the Massgrave command and restart instructions.
- Install the current Microsoft-signed x64 OneDrive client silently, retaining an existing same/newer version. Enable Files On-Demand, prevent automatic sign-in and new known-folder backup, and configure the cloud filter driver.
- Add OneDrive/cloud content to daily Storage Sense with a one-day inactivity threshold. Keep Downloads/Recycle Bin deletion disabled and report when the native service/task is unavailable; Disk Cleanup does not cover cloud dehydration.
- Validate layout pins, note contents, cleanup scope and OneDrive installation/preferences using harmless fixtures and mocked settings.

## 0.3.1, 2026-12-10

- Use the short `irm ... | iex` install command in the README.
- Launch the verified setup worker in a child Windows PowerShell process with execution-policy Bypass so the short bootstrap works under the default Restricted policy. Preserve worker failure exit codes and the caller policy.

## 0.3.0, 2026-12-10

- Replace the results table with plain-English completion messages, keeping failures, skipped changes and manual actions explicit.
- Prompt twice for the built-in local Administrator password using asterisk masking; support renamed accounts, blank-to-skip, confirmation retries and Windows password-policy rejection.
- Open the complete Massgrave Method 1 menu in a separate interactive PowerShell window for manual edition conversion and activation. No activation switches are passed.
- Add non-destructive regression checks for password handling, truthful summary states and the manual menu launcher; update package checksums.

## 0.2.3, 2026-11-01

- Remove the blanket LocalSubnet override that fails on Windows logical-endpoint firewall rules.
- Enable both sharing groups for all active profiles, including Public, while preserving existing address/port/endpoint filters.
- Add installer `-SharingOnly` mode for repairs without reinstalling applications or downloading the licence.
- Include the failing rule name in errors, and test logical-endpoint constraints alongside Public and mixed profiles.

## 0.2.2, 2026-10-31

- Fix unsafe registry key creation: open/create existing keys non-destructively and preserve sibling values and child keys on repeated writes.
- Enable discovery and file/printer sharing for all detected active firewall profiles, including Public, with inbound LocalSubnet scope and native outbound scopes preserved.
- Print complete failure messages after the summary table.
- Add Windows regression checks using an isolated test registry key and mocked Public/mixed-network firewall commands.

## 0.2.1, 2026-10-31

- Integrate the configured Google Drive WinRAR licence download into the main installer and document the automatic install flow.
- Prefer local licence files, allow a URL override or download opt-out, and remove downloaded licence bytes with the installer staging directory.
- Reject sign-in/confirmation pages and truncated registration files before executing setup; add synthetic fixture checks without downloading a real licence in CI.

## 0.2.0, 2026-10-31

- Add Chrome defaults for new profiles, preserve unrelated associations, and report when an existing user still needs the Windows default-browser selection.
- Disable a narrow optional consumer-service list and save original startup types for restoration.
- Enable daily Storage Sense where available, excluding Downloads, Recycle Bin and cloud dehydration.
- Schedule Windows-managed cleanup for eligible old update files and temporary files, with pending-servicing checks and a protected SYSTEM worker.
- Add Windows tests for browser XML merging and the allowed service/cleanup scope.

## 0.1.0, 2026-10-31

- Package the consolidated Windows Server 2022 setup baseline.
- Add an online/local installer with commit-consistent downloads and SHA-256 checks.
- Remove the embedded WinRAR licence; accept a local licence file instead.
- Configure the entire discovery and sharing groups for all active supported profiles together, fixing the last-profile-wins bug.
- Keep taskbar ordering and Edge unpinning manual, matching the accepted baseline.
- Add logs, a final failure signal, a layout-policy removal script, documentation and a Windows validation workflow.

Initial GitHub release. Full Windows integration testing is still required.
