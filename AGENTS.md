# Kanto

Validate changes with `nix fmt`, `nix flake check`, and `just check-k8s` (for `k8s/`).
Comin reconciles hosts and Flux reconciles Kubernetes from `master`; never deploy, reconcile, or restart deployment services manually unless explicitly requested.
Edit secrets with `just sops-edit` and rekey after `keys/` changes with `just sops-rekey`.
