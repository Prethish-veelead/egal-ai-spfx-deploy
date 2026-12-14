# Legal Document Comparison — One-Click Azure Deployment

This repository hosts the Azure ARM template, Portal UI definition, and backend package for deploying the **Legal Document Comparison** AI backend into a customer's own Azure subscription (**Bring Your Own Azure / BYOA**).

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2FPrethish-veelead%2Flegal-ai-spfx-deploy%2Fmain%2Fazuredeploy.json/createUIDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2FPrethish-veelead%2Flegal-ai-spfx-deploy%2Fmain%2FcreateUiDefinition.json)

## Repository Structure

```text
legal-ai-spfx-deploy/
├── README.md                     # Overview & one-click Deploy to Azure button
├── azuredeploy.json              # Compiled ARM template for Azure Portal deployment
├── createUiDefinition.json       # Custom Azure Portal deployment wizard UI
├── main.bicep                    # Bicep source template
└── legal-ai-backend-v1.0.zip     # Packaged Node.js 24 Azure Functions backend
```

## What Gets Deployed

- **Azure OpenAI (`S0`)** with `gpt-4o-mini` and `gpt-4.1-mini` model deployments
- **Azure Function App** (Node.js 24, Flex Consumption `FC1`, Managed Identity enabled)
- **Storage Account** + Flex Consumption deployment container
- **Application Insights** + Log Analytics Workspace
- **Automated Security & CORS:** Registers the Entra ID App (`access_as_user`), enables Easy Auth, and configures SharePoint CORS from the provided `SharePoint Site URL`

## Post-Deployment Connection (SPFx)

After deployment finishes, open the **Outputs** tab in Azure Portal and copy these two values into the Legal SPFx web part's **Complete AI Setup** screen:

1. `functionAppUrl`
2. `entraClientId`
