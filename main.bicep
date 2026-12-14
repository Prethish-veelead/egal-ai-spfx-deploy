@description('Azure region for all Legal AI resources (must support Azure OpenAI gpt-4o-mini & gpt-4.1-mini).')
@allowed([
  'eastus2'
  'eastus'
  'westus'
  'westus3'
  'swedencentral'
  'uksouth'
  'australiaeast'
])
param location string = 'eastus2'

@description('Full SharePoint site URL where Legal Document Comparison is installed (e.g. https://contoso.sharepoint.com/sites/LegalDocComparison).')
param sharePointSiteUrl string

@description('SharePoint document library name storing contract documents.')
param sharePointLibrary string = 'LDC_ContractDocuments'

@description('Unique prefix used to name Azure resources.')
@minLength(3)
@maxLength(12)
param namePrefix string = 'ldc${take(uniqueString(resourceGroup().id), 6)}'

@description('Display name for the Entra ID App Registration (must match package-solution.json webApiPermissionRequests resource name).')
param entraAppDisplayName string = 'Legal-Document-Comparison-API'

@description('Primary Azure OpenAI deployment name for clause extraction.')
param openAiDeploymentName string = 'gpt-4o-mini'

@description('Secondary Azure OpenAI deployment name for document comparison.')
param openAiCompareDeploymentName string = 'gpt-4.1-mini'

@description('Optional public HTTPS URL to the compiled Legal AI Function App .zip package (WEBSITE_RUN_FROM_PACKAGE).')
param packageZipUrl string = 'https://raw.githubusercontent.com/Prethish-veelead/legal-ai-spfx-deploy/main/legal-ai-backend-v1.0.zip'

@description('Automatically register the Entra ID App and configure Easy Auth during deployment.')
param autoConfigureEntra bool = true

var cleanPrefix = toLower(replace(namePrefix, '-', ''))
var uniqueSuffix = uniqueString(resourceGroup().id, cleanPrefix)
var storageName = take('st${cleanPrefix}${uniqueSuffix}', 24)
var openAiName = 'aoai-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var planName = 'asp-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var functionAppName = 'func-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var appInsightsName = 'appi-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var logAnalyticsName = 'log-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var deployContainerName = 'app-package-${take(cleanPrefix, 12)}'
var scriptIdentityName = 'id-deploy-${take(uniqueSuffix, 6)}'

// Extract https://<tenant>.sharepoint.com origin from full SharePoint site URL
var spParts = split(sharePointSiteUrl, '/')
var sharePointOrigin = '${spParts[0]}//${spParts[2]}'

// Built-in role: Cognitive Services OpenAI User
var openAiUserRoleId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd')

// 1. Storage Account (Required for Azure Functions + Flex Consumption deployment container)
resource storageAccount 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageName
  location: location
  sku: {
    name: 'Standard_LRS'
  }
  kind: 'StorageV2'
  properties: {
    supportsHttpsTrafficOnly: true
    minimumTlsVersion: 'TLS1_2'
    allowBlobPublicAccess: false
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storageAccount
  name: 'default'
}

resource deploymentContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobService
  name: deployContainerName
  properties: {
    publicAccess: 'None'
  }
}

// 2. Log Analytics & Application Insights
resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: logAnalyticsName
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
    retentionInDays: 30
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: appInsightsName
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logAnalytics.id
  }
}

// 3. Azure OpenAI Service + Model Deployments
resource openAi 'Microsoft.CognitiveServices/accounts@2024-10-01' = {
  name: openAiName
  location: location
  kind: 'OpenAI'
  sku: {
    name: 'S0'
  }
  properties: {
    customSubDomainName: openAiName
    publicNetworkAccess: 'Enabled'
  }
}

resource gpt4oMiniDeployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = {
  parent: openAi
  name: openAiDeploymentName
  sku: {
    name: 'GlobalStandard'
    capacity: 10
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: 'gpt-4o-mini'
      version: '2024-07-18'
    }
  }
}

resource gpt41MiniDeployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = {
  parent: openAi
  name: openAiCompareDeploymentName
  dependsOn: [
    gpt4oMiniDeployment
  ]
  sku: {
    name: 'GlobalStandard'
    capacity: 50
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: 'gpt-4.1-mini'
      version: '2025-04-14'
    }
  }
}

// 4. Flex Consumption App Service Plan (FC1) + Node.js 24 Function App
resource hostingPlan 'Microsoft.Web/serverfarms@2023-12-01' = {
  name: planName
  location: location
  kind: 'functionapp'
  sku: {
    name: 'FC1'
    tier: 'FlexConsumption'
  }
  properties: {
    reserved: true
  }
}

var storageConnectionString = 'DefaultEndpointsProtocol=https;AccountName=${storageAccount.name};EndpointSuffix=${environment().suffixes.storage};AccountKey=${storageAccount.listKeys().keys[0].value}'

var baseAppSettings = [
  {
    name: 'AzureWebJobsStorage'
    value: storageConnectionString
  }
  {
    name: 'DEPLOYMENT_STORAGE_CONNECTION_STRING'
    value: storageConnectionString
  }
  {
    name: 'APPLICATIONINSIGHTS_CONNECTION_STRING'
    value: appInsights.properties.ConnectionString
  }
  {
    name: 'AZURE_TENANT_ID'
    value: subscription().tenantId
  }
  {
    name: 'AZURE_CLIENT_ID'
    value: autoConfigureEntra ? (entraSetupScript.?properties.?outputs.?clientId ?? '') : ''
  }
  {
    name: 'AZURE_CLIENT_SECRET'
    value: autoConfigureEntra ? (entraSetupScript.?properties.?outputs.?clientSecret ?? '') : ''
  }
  {
    name: 'SHAREPOINT_SITE_URL'
    value: sharePointSiteUrl
  }
  {
    name: 'SHAREPOINT_LIBRARY'
    value: sharePointLibrary
  }
  {
    name: 'AZURE_OPENAI_ENDPOINT'
    value: openAi.properties.endpoint
  }
  {
    name: 'AZURE_OPENAI_API_KEY'
    value: openAi.listKeys().key1
  }
  {
    name: 'AZURE_OPENAI_DEPLOYMENT'
    value: openAiDeploymentName
  }
  {
    name: 'AZURE_OPENAI_COMPARE_DEPLOYMENT'
    value: openAiCompareDeploymentName
  }
  {
    name: 'AZURE_OPENAI_API_VERSION'
    value: '2024-10-21'
  }
]

var packageAppSetting = empty(packageZipUrl) ? [] : [
  {
    name: 'WEBSITE_RUN_FROM_PACKAGE'
    value: packageZipUrl
  }
]

resource functionApp 'Microsoft.Web/sites@2023-12-01' = {
  name: functionAppName
  location: location
  kind: 'functionapp,linux'
  identity: {
    type: 'SystemAssigned'
  }
  dependsOn: [
    deploymentContainer
    gpt41MiniDeployment
  ]
  properties: {
    serverFarmId: hostingPlan.id
    httpsOnly: true
    functionAppConfig: {
      deployment: {
        storage: {
          type: 'blobContainer'
          value: '${storageAccount.properties.primaryEndpoints.blob}${deployContainerName}'
          authentication: {
            type: 'StorageAccountConnectionString'
            storageAccountConnectionStringName: 'DEPLOYMENT_STORAGE_CONNECTION_STRING'
          }
        }
      }
      runtime: {
        name: 'node'
        version: '24'
      }
      scaleAndConcurrency: {
        instanceMemoryMB: 2048
        maximumInstanceCount: 100
      }
    }
    siteConfig: {
      cors: {
        allowedOrigins: [
          sharePointOrigin
          'https://portal.azure.com'
        ]
        supportCredentials: true
      }
      appSettings: concat(baseAppSettings, packageAppSetting)
    }
  }
}

// 5. Grant Function App Managed Identity access to Azure OpenAI
resource openAiRoleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(openAi.id, functionApp.id, openAiUserRoleId)
  scope: openAi
  properties: {
    roleDefinitionId: openAiUserRoleId
    principalId: functionApp.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

// 6. Optional Entra ID App Registration + Easy Auth Automation
resource scriptIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = if (autoConfigureEntra) {
  name: scriptIdentityName
  location: location
}

resource entraSetupScript 'Microsoft.Resources/deploymentScripts@2023-08-01' = if (autoConfigureEntra) {
  name: 'register-entra-app-${take(uniqueSuffix, 6)}'
  location: location
  kind: 'AzureCLI'
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${scriptIdentity.id}': {}
    }
  }
  properties: {
    azCliVersion: '2.63.0'
    retentionInterval: 'PT1H'
    timeout: 'PT10M'
    cleanupPreference: 'OnSuccess'
    environmentVariables: [
      {
        name: 'APP_DISPLAY_NAME'
        value: entraAppDisplayName
      }
      {
        name: 'FUNC_HOSTNAME'
        value: '${functionAppName}.azurewebsites.net'
      }
    ]
    scriptContent: '''
      set -e
      az login --identity >/dev/null 2>&1 || true

      EXISTING_APP_ID=$(az ad app list --display-name "$APP_DISPLAY_NAME" --query "[0].appId" -o tsv)
      if [ -z "$EXISTING_APP_ID" ]; then
        SCOPE_ID=$(cat /proc/sys/kernel/random/uuid)
        API_JSON=$(cat <<EOF
{"oauth2PermissionScopes":[{"adminConsentDescription":"Allow SharePoint SPFx web part to call Legal AI API","adminConsentDisplayName":"Access Legal AI API","id":"$SCOPE_ID","isEnabled":true,"type":"User","userConsentDescription":"Allow access to Legal AI API","userConsentDisplayName":"Access Legal AI API","value":"access_as_user"}]}
EOF
)
        APP_ID=$(az ad app create --display-name "$APP_DISPLAY_NAME" --sign-in-audience AzureADMyOrg --query appId -o tsv)
        az ad app update --id "$APP_ID" --identifier-uris "api://$APP_ID" --set "api=$API_JSON"
      else
        APP_ID="$EXISTING_APP_ID"
      fi

      SECRET_VAL=$(az ad app credential reset --id "$APP_ID" --display-name "ldc-template-secret" --years 2 --query password -o tsv)
      echo "{\"clientId\":\"$APP_ID\",\"clientSecret\":\"$SECRET_VAL\"}" > "$AZ_SCRIPTS_OUTPUT_PATH"
    '''
  }
}

resource easyAuth 'Microsoft.Web/sites/config@2023-12-01' = if (autoConfigureEntra) {
  parent: functionApp
  name: 'authsettingsV2'
  properties: {
    platform: {
      enabled: true
    }
    globalValidation: {
      requireAuthentication: true
      unauthenticatedClientAction: 'Return401'
    }
    identityProviders: {
      azureActiveDirectory: {
        enabled: true
        registration: {
          openIdIssuer: 'https://sts.windows.net/${subscription().tenantId}/v2.0'
          clientId: autoConfigureEntra ? (entraSetupScript.?properties.?outputs.?clientId ?? '') : ''
        }
        validation: {
          allowedAudiences: [
            autoConfigureEntra ? 'api://${entraSetupScript.?properties.?outputs.?clientId ?? ''}' : ''
          ]
        }
      }
    }
  }
}

output functionAppUrl string = 'https://${functionApp.properties.defaultHostName}'
output functionAppName string = functionApp.name
output openAiEndpoint string = openAi.properties.endpoint
output entraClientId string = autoConfigureEntra ? (entraSetupScript.?properties.?outputs.?clientId ?? '') : 'Manual setup selected'
output sharePointOriginAllowed string = sharePointOrigin
