#!/bin/sh

# Create policies
vault policy write admins policy-admins.hcl
vault policy write ops policy-ops.hcl
vault policy write superadmin policy-superadmin.hcl
vault policy write k8s-read policy-k8s-read.hcl
vault policy write vkube-admin policy-vkube-admin.hcl
vault policy write vkube-view policy-vkube-view.hcl
vault policy write vso-sea1-nepeat-binventory policy-vso-sea1-nepeat-binventory.hcl
vault policy write vso-sea1-nepeat-papers policy-vso-sea1-nepeat-papers.hcl
vault policy write vso-sea1-nepeat-sugar policy-vso-sea1-nepeat-sugar.hcl
vault policy write vso-sea1-capy-docks policy-vso-sea1-capy-docks.hcl

# Kubernetes auth roles for apps that must not use k8s-read
vault write auth/kubernetes-sea1/role/vso-nepeat-binventory \
    bound_service_account_names=binventory \
    bound_service_account_namespaces=nepeat-binventory \
    audience=vault \
    token_policies=vso-sea1-nepeat-binventory \
    token_ttl=1h \
    token_max_ttl=1h

vault write auth/kubernetes-sea1/role/vso-nepeat-papers \
    bound_service_account_names=papers-vso \
    bound_service_account_namespaces=nepeat-papers \
    audience=vault \
    token_policies=vso-sea1-nepeat-papers \
    token_ttl=1h \
    token_max_ttl=1h

vault write auth/kubernetes-sea1/role/vso-nepeat-sugar \
    bound_service_account_names=sugar \
    bound_service_account_namespaces=nepeat-sugar \
    audience=vault \
    token_policies=vso-sea1-nepeat-sugar \
    token_ttl=1h \
    token_max_ttl=1h

vault write auth/kubernetes-sea1/role/vso-capy-docks \
    bound_service_account_names=capy-docks-vault \
    bound_service_account_namespaces=capy-docks \
    audience=vault \
    token_policies=vso-sea1-capy-docks \
    token_ttl=1h \
    token_max_ttl=1h

vault policy write vso-sea1-nepeat-wiki policy-vso-sea1-nepeat-wiki.hcl

vault write auth/kubernetes-sea1/role/vso-nepeat-wiki \
    bound_service_account_names=wiki \
    bound_service_account_namespaces=nepeat-wiki \
    audience=vault \
    token_policies=vso-sea1-nepeat-wiki \
    token_ttl=1h \
    token_max_ttl=1h

vault policy write vso-sea1-slop policy-vso-sea1-slop.hcl

vault write auth/kubernetes-sea1/role/vso-slop \
    bound_service_account_names=slop-vault \
    bound_service_account_namespaces=slop \
    audience=vault \
    token_policies=vso-sea1-slop \
    token_ttl=1h \
    token_max_ttl=1h
