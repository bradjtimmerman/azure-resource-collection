#!/usr/bin/env bash
set -e

# Safety checks
command -v az >/dev/null 2>&1 || { echo "❌ az not installed"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "❌ jq not installed"; exit 1; }

HIERARCHY_FILE="azure_hierarchy.csv"
RBAC_FILE="azure_role_assignments.csv"

echo "ParentScope,ChildType,ChildId,ChildName" > "$HIERARCHY_FILE"
echo "Scope,ScopeType,RoleName,PrincipalName,PrincipalType,PrincipalId" > "$RBAC_FILE"

########################################
# Collect RBAC for a given scope
########################################
collect_rbac() {
    local SCOPE=$1
    local SCOPE_TYPE=$2

    az role assignment list --scope "$SCOPE" -o json |
    jq -c '.[]' | while read -r r; do
        ROLE=$(echo "$r" | jq -r '.roleDefinitionName')
        PNAME=$(echo "$r" | jq -r '.principalName // "Unknown"')
        PTYPE=$(echo "$r" | jq -r '.principalType')
        PID=$(echo "$r" | jq -r '.principalId')

        echo "$SCOPE,$SCOPE_TYPE,$ROLE,$PNAME,$PTYPE,$PID" >> "$RBAC_FILE"
    done
}

########################################
# Recursive Management Group processing
########################################
process_mg() {
    local MG_ID=$1
    local PARENT=$2

    MG_SCOPE="/providers/Microsoft.Management/managementGroups/$MG_ID"

    # Collect RBAC at MG level
    collect_rbac "$MG_SCOPE" "ManagementGroup"

    az account management-group show \
        --name "$MG_ID" \
        --expand \
        -o json |
    jq -c '.children[]?' | while read -r child; do

        TYPE=$(echo "$child" | jq -r '.type')
        ID=$(echo "$child" | jq -r '.id')
        NAME=$(echo "$child" | jq -r '.name')

        echo "$MG_ID,$TYPE,$ID,$NAME" >> "$HIERARCHY_FILE"

        # Child Management Group
        if [[ "$TYPE" == "/providers/Microsoft.Management/managementGroups" ]]; then
            process_mg "$NAME" "$MG_ID"

        # Subscription
        elif [[ "$TYPE" == "/subscriptions" ]]; then
            SUB_SCOPE="/subscriptions/$NAME"
            collect_rbac "$SUB_SCOPE" "Subscription"
        fi
    done
}

########################################
# Start from root management groups
########################################
az account management-group list --query "[].name" -o tsv | while read -r ROOT_MG; do
    process_mg "$ROOT_MG" "ROOT"
done

echo "✅ Hierarchy written to $HIERARCHY_FILE"
echo "✅ RBAC written to $RBAC_FILE"