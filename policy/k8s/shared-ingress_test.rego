package main

import rego.v1

test_standalone_openwebui_ingress_allowed if {
	count(deny) == 0 with input as [{
		"kind": "Ingress",
		"metadata": {
			"name": "openwebui",
			"namespace": "open-webui",
		},
	}]
}

test_proxy_group_on_openwebui_denied if {
	count(deny) == 1 with input as [{
		"kind": "Ingress",
		"metadata": {
			"name": "openwebui",
			"namespace": "open-webui",
			"annotations": {"tailscale.com/proxy-group": "kanto"},
		},
	}]
}

test_proxy_group_on_comfyui_denied if {
	count(deny) == 1 with input as [{
		"kind": "Ingress",
		"metadata": {
			"name": "comfyui",
			"namespace": "comfyui",
			"annotations": {"tailscale.com/proxy-group": "kanto"},
		},
	}]
}
