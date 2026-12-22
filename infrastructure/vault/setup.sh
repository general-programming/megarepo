#!/bin/sh

# Create policies
vault policy write admins policy-admins.hcl
vault policy write ops policy-ops.hcl
vault policy write k8s-read policy-k8s-read.hcl
vault policy write vkube-admin policy-vkube-admin.hcl
vault policy write vkube-view policy-vkube-view.hcl
