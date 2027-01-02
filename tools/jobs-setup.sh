(
# Run in Google Cloud Shell; running it again is safe and reuses what it already made.
# Makes a Firebase project separate from thelorelist, takes the first free name from NAMES, and lets
# the private repo lorenzamottinelli/thelorejobs publish to it. No key or password is created.
set -e
DONE=""; trap '[ -n "$DONE" ] || echo "NOT FINISHED. Send Claude a screenshot of this. You can paste the line again safely."' EXIT
echo "Setting up thelorejobs. This takes a few minutes, keep this page open."
NAMES="thelorejobs the-lore-jobs thelorejoblist thelorejobslist thelorejobs-la"
R=lorenzamottinelli/thelorejobs; ME=$(gcloud config get-value account 2>/dev/null); export CLOUDSDK_CORE_DISABLE_PROMPTS=1
[ -n "$ME" ] || { echo "STOP: no Google account is signed in here"; exit 1; }
# New projects take a few minutes to accept requests, so steps are tried again before giving up.
try() { local i; for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; [ $i = 8 ] || { echo "Google is not ready yet, trying again in 30 seconds ($i of 7)"; sleep 30; }; done; return 1; }
has() { "$@" >/dev/null 2>&1; }
P=""
for X in $NAMES; do has gcloud projects describe $X && { P=$X; echo "Using your project $P"; break; }; done
if [ -z "$P" ]; then for X in $NAMES; do
  if OUT=$(gcloud projects create $X --name "The Lore Jobs" 2>&1); then P=$X; echo "Made the project $P"; break; fi
  echo "$OUT" | grep -qiE "already in use|already exists" || { echo "$OUT"; echo "STOP: could not make the project"; exit 1; }
  echo "Project name $X is taken, trying the next"
done; fi
[ -n "$P" ] || { echo "STOP: every project name on the list is taken"; exit 1; }
export GOOGLE_CLOUD_PROJECT=$P; SA=github-deploy@$P.iam.gserviceaccount.com
try gcloud services enable firebase.googleapis.com firebasehosting.googleapis.com firebaserules.googleapis.com firestore.googleapis.com \
  identitytoolkit.googleapis.com iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com cloudresourcemanager.googleapis.com --project $P
N=$(gcloud projects describe $P --format "value(projectNumber)")
FB="npx --yes firebase-tools@15 --project $P --non-interactive"
$FB projects:addfirebase $P || echo "(fine if Firebase was already on)"
call() { curl -sS -H "Authorization: Bearer $(gcloud auth print-access-token)" -H "x-goog-user-project: $P" -H "Content-Type: application/json" "$@"; }
NOTYET='Propagation|serviceUsageConsumer|SERVICE_DISABLED|has not been used|PERMISSION_DENIED|UNAVAILABLE|INTERNAL'
api() { # prints the reply; waits while the answer is "not ready yet"
  local i O; for i in $(seq 20); do O=$(call "$@") || O=UNAVAILABLE
    echo "$O" | grep -qE "$NOTYET" || break
    echo "Waiting for Google to get the new project ready ($i of 20)" >&2; sleep 20; done; echo "$O"; }
H=https://firebasehosting.googleapis.com/v1beta1/projects/$P/sites; W=""
for X in $NAMES; do
  LIST=$(api "$H?pageSize=50")
  if echo "$LIST" | grep -q '"error"'; then echo "$LIST"; echo "STOP: Google refused the request"; exit 1; fi
  echo "$LIST" | grep -q "/sites/$X\"" && { W=$X; break; }
  OUT=$(api -X POST -d '{}' "$H?siteId=$X")
  echo "$OUT" | grep -q '"defaultUrl"' && { W=$X; break; }
  echo "$OUT" | grep -qiE 'reserved|already exists|ALREADY_EXISTS|Invalid name' || { echo "$OUT"; echo "STOP: Google refused the request"; exit 1; }
  echo "Address $X.web.app is taken, trying the next"
done
[ -n "$W" ] || { echo "STOP: none of the addresses could be made"; exit 1; }
echo "The address will be https://$W.web.app"
mkdir -p ~/thelorejobs/public && cd ~/thelorejobs
echo '<!DOCTYPE html><meta name="robots" content="noindex"><title>The Lore Jobs</title><p>Opening soon.' > public/index.html
cat > firestore.rules <<RULES
rules_version = '2';
service cloud.firestore {
  match /databases/{db}/documents {
    function owner() { return request.auth != null && request.auth.token.email == '$ME' && request.auth.token.email_verified == true; }
    match /board/{id} { allow read: if owner(); }
    match /status/{id} {
      allow read, delete: if owner();
      allow create, update: if owner() && request.resource.data.keys().hasOnly(['s','at'])
        && request.resource.data.s in ['saved','applied','rejected'];
    }
  }
}
RULES
cat > firebase.json <<JSON
{"hosting":{"site":"$W","public":"public"},"firestore":{"rules":"firestore.rules"},"auth":{"providers":{"googleSignIn":{"oAuthBrandDisplayName":"The Lore Jobs","supportEmail":"$ME","authorizedRedirectUris":["https://$W.web.app/__/auth/handler","https://$P.firebaseapp.com/__/auth/handler"]}}}}
JSON
has gcloud firestore databases describe --project $P || try gcloud firestore databases create --location eur3 --project $P
try $FB deploy --only firestore:rules
try $FB deploy --only auth && {
  C=https://identitytoolkit.googleapis.com/admin/v2/projects/$P/config
  D=$(api $C | python3 -c "import json,sys; d=json.load(sys.stdin)['authorizedDomains']; print(json.dumps({'authorizedDomains': d+[x for x in ['$W.web.app'] if x not in d]}))")
  api -X PATCH -d "$D" "$C?updateMask=authorizedDomains" | grep -q "$W.web.app"
} && OK=yes || OK=no
try $FB deploy --only hosting
has gcloud iam service-accounts describe $SA --project $P || { try gcloud iam service-accounts create github-deploy --project $P; sleep 10; }
has gcloud iam workload-identity-pools describe github --location global --project $P || try gcloud iam workload-identity-pools create github --location global --project $P
has gcloud iam workload-identity-pools providers describe repo --workload-identity-pool github --location global --project $P || \
try gcloud iam workload-identity-pools providers create-oidc repo --location global --workload-identity-pool github --project $P \
  --issuer-uri https://token.actions.githubusercontent.com \
  --attribute-mapping "google.subject=assertion.sub,attribute.repository=assertion.repository" \
  --attribute-condition "assertion.repository=='$R' && assertion.ref=='refs/heads/main'"
sleep 10
try gcloud iam service-accounts add-iam-policy-binding $SA --role roles/iam.workloadIdentityUser --project $P --format none \
  --member "principalSet://iam.googleapis.com/projects/$N/locations/global/workloadIdentityPools/github/attribute.repository/$R"
for ROLE in roles/firebasehosting.admin roles/datastore.user; do
  try gcloud projects add-iam-policy-binding $P --role $ROLE --member serviceAccount:$SA --condition None --format none; done
[ $OK = yes ] || echo "ALMOST DONE: the Google sign-in step failed. Please send Claude the red lines above."
DONE=1; echo "FINISHED. Address: https://$W.web.app   Project: $P   Number: $N   Opens for: $ME"
)
