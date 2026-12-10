// Azure resources for the demo. `azd up` deploys this file.

@description('Location of the resources.')
param location string = resourceGroup().location

@description('Subject prefix in the tokens that GitHub gives to the workflows of your repository. To get it, run: gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix')
param githubSubjectPrefix string

var suffix = uniqueString(resourceGroup().id)

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: 'log-${suffix}'
  location: location
  properties: {
    sku: {
      name: 'PerGB2018'
    }
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: 'appi-${suffix}'
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: workspace.id
  }
}

// Local authentication stays enabled, because this file creates the feature flag by using access keys.
// The app and the workflows use Microsoft Entra ID.
resource appConfiguration 'Microsoft.AppConfiguration/configurationStores@2024-06-01' = {
  name: 'appcs-${suffix}'
  location: location
  sku: {
    name: 'free'
  }
}

// Lets you run the app.
resource appConfigurationDataOwner 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(appConfiguration.id, deployer().objectId, 'App Configuration Data Owner')
  scope: appConfiguration
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '5ae67dd6-50cb-40e7-96ff-dc2bfa4b606b')
    principalId: deployer().objectId
  }
}

// The feature flag that the workflows roll out. It starts at 0%.
resource betaFeatureFlag 'Microsoft.AppConfiguration/configurationStores/keyValues@2024-06-01' = {
  parent: appConfiguration
  name: '.appconfig.featureflag~2FBeta'
  properties: {
    contentType: 'application/vnd.microsoft.appconfig.ff+json;charset=utf-8'
    value: string({
      id: 'Beta'
      enabled: true
      conditions: {
        client_filters: [
          {
            name: 'Microsoft.Targeting'
            parameters: {
              Audience: {
                Users: []
                Groups: []
                DefaultRolloutPercentage: 0
              }
            }
          }
        ]
      }
      telemetry: {
        enabled: true
      }
    })
  }
}

// The guardrail alert rule from the tutorial.
module guardrail 'guardrail.bicep' = {
  name: 'guardrail'
  params: {
    appInsightsName: appInsights.name
    location: location
  }
}

// The identity that the workflows use to sign in to Azure. It has no secret.
resource githubIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-github-${suffix}'
  location: location
}

// Trusts the tokens that GitHub gives to workflow jobs that run on the main branch.
resource githubCredential 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = {
  parent: githubIdentity
  name: 'github-main'
  properties: {
    issuer: 'https://token.actions.githubusercontent.com'
    subject: '${githubSubjectPrefix}:ref:refs/heads/main'
    audiences: [
      'api://AzureADTokenExchange'
    ]
  }
}

// Lets the workflows change the feature flag.
resource githubAppConfigurationDataOwner 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(appConfiguration.id, githubIdentity.id, 'App Configuration Data Owner')
  scope: appConfiguration
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '5ae67dd6-50cb-40e7-96ff-dc2bfa4b606b')
    principalId: githubIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// Lets the guarded rollout read the alerts of the guardrail alert rule.
resource githubMonitoringReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, githubIdentity.id, 'Monitoring Reader')
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '43d0d8ad-25c7-4714-9337-8ba259a9fe05')
    principalId: githubIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

output AZURE_APPCONFIGURATION_ENDPOINT string = appConfiguration.properties.endpoint
output APPLICATIONINSIGHTS_CONNECTION_STRING string = appInsights.properties.ConnectionString
output AZURE_CLIENT_ID string = githubIdentity.properties.clientId
output AZURE_TENANT_ID string = tenant().tenantId
