# Legal Document Comparison — One-Click Azure Deployment

This repository deploys the **Legal Document Comparison** AI backend into **your own Azure subscription** (Bring Your Own Azure).

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2FPrethish-veelead%2Flegal-ai-spfx-deploy%2Fmain%2Fazuredeploy.json/createUIDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2FPrethish-veelead%2Flegal-ai-spfx-deploy%2Fmain%2FcreateUiDefinition.json)

## Before you deploy
Someone with the **Entra ID Application Administrator** role (and a Global Administrator for step 3) does this once, in **Microsoft Entra admin center → App registrations**:

1. **New registration** → name `Legal-Document-Comparison-API` → *Single tenant*. Copy the **Application (client) ID**.
2. **Expose an API** → set the Application ID URI to `api://<client id>` → **Add a scope** named `access_as_user` (Admins and users). Then open **Manifest** and set `requestedAccessTokenVersion` (under `api`) to `2`.
3. **API permissions** → Add → Microsoft Graph → **Application permissions** → `Sites.ReadWrite.All` → **Grant admin consent**.
4. **Certificates & secrets** → New client secret → copy the **Value** (shown once).

## Deploy
Click **Deploy to Azure**, pick a subscription and an empty resource group, enter your SharePoint site URL (for example `https://contoso.sharepoint.com/sites/LegalDocComparison`), then paste the client ID and secret from above.

## After deployment (open the deployment's **Outputs** tab)
1. **Sign-in redirect:** in the app registration → Authentication → Add a **Web** redirect URI equal to the `signInRedirectUri` output. Without it, opening `/api/app` in a browser cannot sign in.
2. **Deploy the backend code.** Download `legal-ai-backend-v1.0.zip` from this repository, then run the `deployCodeCommand` output from the folder that holds the zip. The zip URL setting is not used: this hosting plan (Flex Consumption) deploys code by upload.
3. **SPFx connection:** copy `functionAppUrl` and `entraClientId` into the web part's **Complete AI Setup** screen.

## Security model
- The API has **no function key**. Microsoft Entra sign-in (Easy Auth) is the only gate, so do not turn Easy Auth off.
- The backend reads SharePoint with the app registration's own permission, not the signed-in user's. Anyone who can sign in to your tenant and has a token for this API can use it.

## Known gaps
- The SharePoint lists `LDC_Clauses` and `LDC_ProcessingRuns` are not created automatically yet.
- This flow has been validated against Azure (`az deployment group validate`) but not yet run end to end.

## Repository structure
```text
├── README.md
├── azuredeploy.json              # Compiled ARM template
├── createUiDefinition.json       # Azure Portal wizard
├── main.bicep                    # Bicep source
└── legal-ai-backend-v1.0.zip     # Node.js 24 Azure Functions backend
```
