package main

import rego.v1

shared_ingresses := {
	{"namespace": "open-webui", "name": "openwebui"},
	{"namespace": "comfyui", "name": "comfyui"},
}

deny contains msg if {
	some doc in input
	doc.kind == "Ingress"
	target := {
		"namespace": object.get(doc.metadata, "namespace", "default"),
		"name": doc.metadata.name,
	}
	target in shared_ingresses
	annotations := object.get(doc.metadata, "annotations", {})
	object.get(annotations, "tailscale.com/proxy-group", "") != ""
	msg := sprintf(
		"Ingress %s/%s must remain a standalone Tailscale node (do not set tailscale.com/proxy-group) so Morgan's shared access keeps working",
		[target.namespace, target.name],
	)
}
