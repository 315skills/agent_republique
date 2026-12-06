//go:build darwin && cgo

package main

/*
#cgo LDFLAGS: -framework Security -framework CoreFoundation
#include <stdlib.h>
#include <string.h>
#include <Security/Security.h>
#include <Security/SecKeychain.h>

static CFMutableDictionaryRef key_query(const char *slot) {
    CFStringRef account = CFStringCreateWithCString(NULL, slot, kCFStringEncodingUTF8);
    if (!account) return NULL;
    CFMutableDictionaryRef q = CFDictionaryCreateMutable(NULL, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(q, kSecClass, kSecClassGenericPassword);
    CFDictionarySetValue(q, kSecAttrService, CFSTR("Agent Republique"));
    CFDictionarySetValue(q, kSecAttrAccount, account);
    CFRelease(account);
    return q;
}

static OSStatus key_read(const char *slot, bool interactive, char **secret, size_t *length) {
    CFMutableDictionaryRef q = key_query(slot);
    if (!q) return errSecParam;
    CFDictionarySetValue(q, kSecMatchLimit, kSecMatchLimitOne);
    CFDictionarySetValue(q, kSecReturnData, kCFBooleanTrue);
    Boolean allowed = true;
    if (!interactive && (SecKeychainGetUserInteractionAllowed(&allowed) != errSecSuccess ||
                         SecKeychainSetUserInteractionAllowed(false) != errSecSuccess)) {
        CFRelease(q);
        return errSecInteractionNotAllowed;
    }
    CFTypeRef found = NULL;
    OSStatus status = SecItemCopyMatching(q, &found);
    if (status == errSecItemNotFound) {
        CFDictionarySetValue(q, kSecAttrService, CFSTR("Agent " "Republic"));
        status = SecItemCopyMatching(q, &found);
    }
    if (!interactive) SecKeychainSetUserInteractionAllowed(allowed);
    CFRelease(q);
    if (status == errSecSuccess && found && CFGetTypeID(found) == CFDataGetTypeID()) {
        CFDataRef bytes = found;
        *length = CFDataGetLength(bytes);
        if (*length > 0) {
            *secret = malloc(*length);
            if (*secret) memcpy(*secret, CFDataGetBytePtr(bytes), *length);
            else status = errSecAllocate;
        } else status = errSecItemNotFound;
    } else if (status == errSecSuccess) status = errSecItemNotFound;
    if (found) CFRelease(found);
    return status;
}

static OSStatus key_put(const char *slot, const char *secret, size_t length) {
    CFMutableDictionaryRef q = key_query(slot);
    if (!q) return errSecParam;
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)secret, length);
    if (!data) { CFRelease(q); return errSecAllocate; }
    const void *key = kSecValueData;
    const void *value = data;
    CFDictionaryRef values = CFDictionaryCreate(NULL, &key, &value, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    OSStatus status = SecItemUpdate(q, values);
    if (status == errSecItemNotFound) {
        CFDictionarySetValue(q, kSecValueData, data);
        status = SecItemAdd(q, NULL);
    }
    CFRelease(values);
    CFRelease(data);
    CFRelease(q);
    return status;
}
*/
import "C"

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
	"unsafe"
)

type keyRequest struct {
	Token     string
	Operation string
	Slot      string
	Secret    string
}

type keyResponse struct {
	Secret string `json:",omitempty"`
	Code   string `json:",omitempty"`
	Status int    `json:",omitempty"`
}

func runKeychainBroker(token string, c *channel) error {
	if len(token) < 32 {
		return errors.New("Invalid credential session.")
	}
	dir, err := os.MkdirTemp("/tmp", "ar-key-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	path := filepath.Join(dir, "keychain.sock")
	socket, err := net.Listen("unix", path)
	if err != nil {
		return err
	}
	defer socket.Close()
	if err := c.out.Encode(outbound{Type: "result", Version: protocolVersion, Socket: path}); err != nil {
		return err
	}
	go func() {
		for c.lines.Scan() {
		}
		socket.Close()
	}()
	vault := keyVault{cached: make(map[string]keyResponse)}
	for {
		peer, err := socket.Accept()
		if errors.Is(err, net.ErrClosed) {
			return nil
		}
		if err != nil {
			return err
		}
		go func() {
			defer peer.Close()
			peer.SetReadDeadline(time.Now().Add(5 * time.Second))
			var request keyRequest
			if json.NewDecoder(io.LimitReader(peer, 64*1024)).Decode(&request) != nil ||
				subtle.ConstantTimeCompare([]byte(token), []byte(request.Token)) != 1 {
				return
			}
			if strings.IndexByte(request.Slot, 0) >= 0 || request.Slot == "" || len(request.Slot) > 255 {
				return
			}
			response := vault.execute(request)
			if request.Operation != "read" {
				response.Secret = ""
			}
			peer.SetWriteDeadline(time.Now().Add(5 * time.Second))
			json.NewEncoder(peer).Encode(response)
		}()
	}
}

type keyVault struct {
	mu     sync.Mutex
	cached map[string]keyResponse
}

func (v *keyVault) execute(req keyRequest) keyResponse {
	v.mu.Lock()
	defer v.mu.Unlock()
	slot := C.CString(req.Slot)
	defer C.free(unsafe.Pointer(slot))
	previous, cached := v.cached[req.Slot]
	var answer keyResponse
	switch req.Operation {
	case "put":
		if req.Secret == "" {
			return keyResponse{Code: "credential"}
		}
		secret := C.CString(req.Secret)
		defer C.free(unsafe.Pointer(secret))
		status := C.key_put(slot, secret, C.size_t(len(req.Secret)))
		if status != C.errSecSuccess {
			return keyError(status)
		}
		answer.Secret = req.Secret
	case "read", "status", "unlock":
		if cached && (req.Operation != "unlock" || previous.Secret != "") {
			return previous
		}
		var secret *C.char
		var length C.size_t
		status := C.key_read(slot, C.bool(req.Operation == "unlock"), &secret, &length)
		if secret != nil {
			defer C.free(unsafe.Pointer(secret))
		}
		if status == C.errSecSuccess {
			answer.Secret = C.GoStringN(secret, C.int(length))
		} else {
			answer = keyError(status)
		}
	default:
		return keyResponse{Code: "invalidResponse"}
	}
	v.cached[req.Slot] = answer
	return answer
}

func keyError(status C.OSStatus) keyResponse {
	switch status {
	case C.errSecItemNotFound:
		return keyResponse{Code: "credential"}
	case C.errSecInteractionNotAllowed, C.errSecAuthFailed, C.errSecUserCanceled:
		return keyResponse{Code: "locked"}
	default:
		return keyResponse{Code: "keychain", Status: int(status)}
	}
}

func credentialOperation(address *brokerAddress, operation, slot, secret string) (keyResponse, error) {
	if address == nil || address.Path == "" {
		return keyResponse{}, requestFailure{code: "credentialSession"}
	}
	client, err := net.DialTimeout("unix", address.Path, 5*time.Second)
	if err != nil {
		return keyResponse{}, requestFailure{code: "credentialSession"}
	}
	defer client.Close()
	if err = json.NewEncoder(client).Encode(keyRequest{address.Token, operation, slot, secret}); err != nil {
		return keyResponse{}, requestFailure{code: "credentialSession"}
	}
	var result keyResponse
	if err = json.NewDecoder(io.LimitReader(client, 64*1024)).Decode(&result); err != nil {
		return keyResponse{}, requestFailure{code: "credentialSession"}
	}
	if result.Code != "" {
		return result, requestFailure{code: result.Code, status: result.Status}
	}
	return result, nil
}
