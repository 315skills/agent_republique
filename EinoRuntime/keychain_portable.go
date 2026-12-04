//go:build !darwin || !cgo

package main

type keyResponse struct{ Secret string }

func credentialOperation(_ *brokerAddress, _, _, _ string) (keyResponse, error) {
	return keyResponse{}, requestFailure{code: "credential"}
}

func runKeychainBroker(_ string, _ *channel) error {
	return requestFailure{code: "credential"}
}
