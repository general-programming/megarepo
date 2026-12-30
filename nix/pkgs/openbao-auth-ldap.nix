# LDAP auth plugin for OpenBao. 2.7 dropped it from the binary and nixpkgs does
# not package it yet.
{
  fetchFromGitHub,
  mkOpenbaoPlugin,
}:

mkOpenbaoPlugin (finalAttrs: {
  plugin = "auth-ldap";
  pluginType = "auth";
  pluginName = "ldap";
  version = "0.2.0";

  src = fetchFromGitHub {
    owner = "openbao";
    repo = "openbao-plugins";
    tag = "auth-ldap-v${finalAttrs.version}";
    hash = "sha256-LlwGH3C4eG3dkTb0yWaD6scmJ9OprCULvTmvU7CMvkQ=";
  };

  vendorHash = "sha256-fY20ZgdqLkA+myIDTHKvaBzTqfu2jwu4+FJR0/yNtKU=";

  meta.description = "OpenBao auth plugin for LDAP logins";
})
