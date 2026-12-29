#!/bin/bash
# Run once in Google Cloud Shell. Lets this repository's main branch, and nothing else,
# publish the website. No key or password is created. It can only touch Firebase Hosting.
P=thelorelist; N=465514255521; R=lorenzamottinelli/thelorelist; SA=github-deploy@$P.iam.gserviceaccount.com
gcloud services enable iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com cloudresourcemanager.googleapis.com --project $P
gcloud iam service-accounts create github-deploy --display-name "GitHub: publish the site" --project $P
gcloud iam workload-identity-pools create github --location global --display-name GitHub --project $P
gcloud iam workload-identity-pools providers create-oidc thelorelist --location global --workload-identity-pool github --project $P \
  --issuer-uri https://token.actions.githubusercontent.com \
  --attribute-mapping "google.subject=assertion.sub,attribute.repository=assertion.repository" \
  --attribute-condition "assertion.repository=='$R' && assertion.ref=='refs/heads/main'"
sleep 10
gcloud iam service-accounts add-iam-policy-binding $SA --role roles/iam.workloadIdentityUser --project $P --format none \
  --member "principalSet://iam.googleapis.com/projects/$N/locations/global/workloadIdentityPools/github/attribute.repository/$R"
gcloud projects add-iam-policy-binding $P --role roles/firebasehosting.admin --member serviceAccount:$SA --condition None --format none
echo "--- access given:"
gcloud projects get-iam-policy $P --flatten bindings --filter "bindings.members:$SA" --format "value(bindings.role)"
