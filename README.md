# Azure App Configuration - Feature flag rollout with GitHub Actions

This prototype does what the tutorials [Roll out a feature flag in stages](https://learn.microsoft.com/azure/azure-app-configuration/howto-staged-rollout-azure-pipelines) and [Roll back a feature flag automatically](https://learn.microsoft.com/azure/azure-app-configuration/howto-guarded-rollout-azure-pipelines) do with Azure Pipelines, but with GitHub Actions. It uses the app and the guardrail alert of the [Azure Pipelines example](https://github.com/Azure/AppConfiguration/tree/main/examples/DotNetCore/FeatureFlagRollout).

## Files

| File | What it does |
| --- | --- |
| *azure.yaml* | Tells the Azure Developer CLI (`azd`) that this folder is a project, and prints the values that you need after `azd up`. |
| *infra/main.bicep* | The Azure resources that `azd up` creates: an App Configuration store with the **Beta** feature flag, an Application Insights resource, the guardrail alert, and a managed identity that the workflows use to sign in to Azure. |
| *infra/guardrail.bicep*, *infra/guardrail.kql* | The guardrail alert and its query. The alert fires when requests that get Beta fail more often than requests that don't. |
| *.github/workflows/staged-rollout.yml* | Rolls out Beta to 10%, 50%, and then 100% of users, and waits for you after each step. |
| *.github/workflows/staged-rollout-step.yml* | One step of the staged rollout. It sets the percentage, and then waits for you to approve or reject. If you reject, it sets the percentage back to 0%. |
| *.github/workflows/guarded-rollout.yml* | Rolls out Beta to 10%, 50%, and then 100% of users, and rolls it back if the guardrail alert fires. |
| *.github/workflows/guarded-rollout-step.yml* | One step of the guarded rollout. It sets the percentage, and then checks the guardrail alert 3 times, 5 minutes apart. If the alert fired, it sets the percentage back to 0%. |
| *.github/workflows/set-rollout-percentage.yml* | Sets the rollout percentage of Beta with the Azure CLI. It runs the same script as the tutorials. |
| *app* | A web app that uses Beta, and sends telemetry to Application Insights. |

## Prerequisites

- An Azure subscription in which you can assign roles.
- A GitHub repository for the files in this folder. The staged rollout needs an environment with required reviewers. On the GitHub Free, Pro, and Team plans, required reviewers work only in public repositories.
- The [Azure Developer CLI](https://aka.ms/azd-install), the [GitHub CLI](https://cli.github.com), and the [.NET 10 SDK](https://dotnet.microsoft.com/download).

## Run the demo

Run all commands in this folder, where *azure.yaml* is.

1. Push the files to the `main` branch of your GitHub repository. The workflows can sign in to Azure only when they run on `main`.

1. Get the subject prefix that GitHub puts in the sign-in tokens of your workflows. Replace `OWNER/REPO` with your repository. For repositories created after July 15, 2026, the prefix has the owner and repository IDs, for example `repo:octo-org@123456/octo-repo@456789`.

    ```console
    gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix
    ```

1. Create the Azure resources in *infra/main.bicep*. When `azd up` asks for `githubSubjectPrefix`, enter the prefix.

    ```console
    azd up
    ```

1. Give the workflows the values that they need.

    ```console
    gh secret set AZURE_CLIENT_ID --body "$(azd env get-value AZURE_CLIENT_ID)"
    gh secret set AZURE_TENANT_ID --body "$(azd env get-value AZURE_TENANT_ID)"
    gh secret set AZURE_SUBSCRIPTION_ID --body "$(azd env get-value AZURE_SUBSCRIPTION_ID)"
    gh variable set APP_CONFIGURATION_ENDPOINT --body "$(azd env get-value AZURE_APPCONFIGURATION_ENDPOINT)"
    gh variable set FEATURE_FLAG_NAME --body Beta
    gh variable set GUARDRAIL_RESOURCE_GROUP --body "$(azd env get-value AZURE_RESOURCE_GROUP)"
    gh variable set GUARDRAIL_ALERT_RULE --body beta-rollout-guardrail
    ```

1. In your repository, go to **Settings** > **Environments**, and create an environment named `rollout-approval`. Under **Required reviewers**, add yourself, and then select **Save protection rules**. **If the environment has no required reviewers, the staged rollout doesn't wait for you.**

### Staged rollout

Go to **Actions** > **Staged rollout**, and select **Run workflow**. After each step, open the run, and select **Review deployments**. Approve to go to the next step, or reject to set the percentage back to 0%.

### Guarded rollout

1. Set `AZURE_APPCONFIGURATION_ENDPOINT` and `APPLICATIONINSIGHTS_CONNECTION_STRING` in *app/appsettings.json* or as environment variables, and then start the app. Keep it running. The app simulates 2,000 users. Every 30 seconds, it prints how many requests got Beta and how many failed.

    ```console
    dotnet run --project app
    ```

1. Go to **Actions** > **Guarded rollout**, and select **Run workflow**. The Beta feature has a bug that fails 20% of its requests, so the alert fires, and the workflow rolls Beta back to 0% within 15 minutes.

## Differences from Azure Pipelines

| | Azure Pipelines | GitHub Actions |
| --- | --- | --- |
| Reuse a rollout step | Templates | Reusable workflows |
| Sign in to Azure | Service connection | `azure/login` with OpenID Connect, and a federated credential for the `main` branch |
| Wait for a person | `ManualValidation@1` task. You set the approvers and the timeout in YAML. | Environment with required reviewers. You set the reviewers in the repository settings. |
| Nobody decides | After `timeoutInMinutes` (1 day in the tutorial), the step is rejected and rolls back. | The step waits up to 30 days, and then GitHub cancels the run, so the feature flag isn't rolled back. You can't set a shorter time. |
| Cancel the run | The feature flag isn't rolled back. | Same |
| Wait between alert checks | `Delay@1` task in an agentless job. It doesn't use an agent. | `sleep` in a job. It uses a runner for about 15 minutes for each step. |
| Check the alert | `AzureMonitor@1` task | `az rest` with the same query as the task |
