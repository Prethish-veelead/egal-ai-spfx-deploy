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

@description('Application (client) ID of the Entra ID app registration the admin created BEFORE deploying (see README, step 1). Sign-in is the only gate to the API, so this is required.')
@minLength(36)
@maxLength(36)
param entraClientId string

@description('Client secret of that app registration. Used by the backend to read SharePoint through Microsoft Graph.')
@secure()
param entraClientSecret string

@description('Primary Azure OpenAI deployment name for clause extraction.')
param openAiDeploymentName string = 'gpt-4o-mini'

@description('Secondary Azure OpenAI deployment name for document comparison.')
param openAiCompareDeploymentName string = 'gpt-4.1-mini'

var cleanPrefix = toLower(replace(namePrefix, '-', ''))
var uniqueSuffix = uniqueString(resourceGroup().id, cleanPrefix)
var storageName = take('st${cleanPrefix}${uniqueSuffix}', 24)
var openAiName = 'aoai-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var planName = 'asp-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var functionAppName = 'func-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var appInsightsName = 'appi-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var logAnalyticsName = 'log-${cleanPrefix}-${take(uniqueSuffix, 6)}'
var deployContainerName = 'app-package-${take(cleanPrefix, 12)}'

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
    value: entraClientId
  }
  {
    name: 'AZURE_CLIENT_SECRET'
    value: entraClientSecret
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
      appSettings: baseAppSettings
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

// 6. Easy Auth: Microsoft Entra sign-in is the ONLY gate to the API (endpoints use authLevel "anonymous").
// The app registration is created by the admin BEFORE deploying (see README), so this template needs no Graph rights.
resource easyAuth 'Microsoft.Web/sites/config@2023-12-01' = {
  parent: functionApp
  name: 'authsettingsV2'
  properties: {
    platform: {
      enabled: true
    }
    globalValidation: {
      requireAuthentication: true
      unauthenticatedClientAction: 'RedirectToLoginPage'
      redirectToProvider: 'azureactivedirectory'
    }
    identityProviders: {
      azureActiveDirectory: {
        enabled: true
        registration: {
          openIdIssuer: '${environment().authentication.loginEndpoint}${subscription().tenantId}/v2.0'
          clientId: entraClientId
          clientSecretSettingName: 'AZURE_CLIENT_SECRET'
        }
        validation: {
          allowedAudiences: [
            'api://${entraClientId}'
            entraClientId
          ]
        }
      }
    }
  }
}

output functionAppUrl string = 'https://${functionApp.properties.defaultHostName}'
output functionAppName string = functionApp.name
output openAiEndpoint string = openAi.properties.endpoint
output entraClientId string = entraClientId
output sharePointOriginAllowed string = sharePointOrigin
output signInRedirectUri string = 'https://${functionApp.properties.defaultHostName}/.auth/login/aad/callback'
output deployCodeCommand string = 'az functionapp deployment source config-zip -g ${resourceGroup().name} -n ${functionApp.name} --src legal-ai-backend-v1.0.zip'
