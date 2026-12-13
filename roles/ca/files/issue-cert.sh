# Runs inside the OpenBao pod. stdin: the token. Argument: domain. Prints the
# new certificate and its private key as JSON.
set -eu
IFS= read -r BAO_TOKEN
export BAO_TOKEN
bao write -format=json pki/issue/server common_name="*.$1" alt_names="$1"
