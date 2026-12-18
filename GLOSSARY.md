# OpenUsage

A macOS menu-bar app that shows the provider-reported usage limits of the AI coding accounts a user
adds in the app.

## Mistral

**Mistral organization**:
The Mistral account that owns plans, keys and allowances. Every Mistral usage figure belongs to the
organization, never to the key that read it.
_Avoid_: Workspace, key usage

**Vibe allowance**:
The Vibe usage included each month in a Mistral organization's plan, reported as a share used and a
reset date.
_Avoid_: Vibe budget, subscription usage, Monthly

**Pay-as-you-go**:
Whether Vibe keeps working, billed extra, once the Vibe allowance is used up.
_Avoid_: PAYG, overage

**API allowance**:
The API credit included each month with a Mistral organization's plan, for API use outside Vibe,
reported as a share used and a reset date.
_Avoid_: API budget, API credit, API usage, monthly usage, spend
