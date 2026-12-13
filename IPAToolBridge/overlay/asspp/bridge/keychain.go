package main

/*
#cgo LDFLAGS: -framework Security -framework CoreFoundation
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <stdlib.h>
#include <string.h>

// Generic password items of one service, kept on this device only: not synced
// through iCloud Keychain and not restored to another device from a backup.
static CFMutableDictionaryRef asspp_keychain_query(const char *service, const char *account) {
	CFMutableDictionaryRef query = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFDictionarySetValue(query, kSecClass, kSecClassGenericPassword);
	CFDictionarySetValue(query, kSecAttrSynchronizable, kCFBooleanFalse);
	CFDictionarySetValue(query, kSecUseDataProtectionKeychain, kCFBooleanTrue);
	CFStringRef serviceString = CFStringCreateWithCString(NULL, service, kCFStringEncodingUTF8);
	CFDictionarySetValue(query, kSecAttrService, serviceString);
	CFRelease(serviceString);
	if (account != NULL) {
		CFStringRef accountString = CFStringCreateWithCString(NULL, account, kCFStringEncodingUTF8);
		CFDictionarySetValue(query, kSecAttrAccount, accountString);
		CFRelease(accountString);
	}
	return query;
}

static int asspp_keychain_get(const char *service, const char *account, void **bytes, long *length) {
	CFMutableDictionaryRef query = asspp_keychain_query(service, account);
	CFDictionarySetValue(query, kSecReturnData, kCFBooleanTrue);
	CFDictionarySetValue(query, kSecMatchLimit, kSecMatchLimitOne);
	CFTypeRef result = NULL;
	OSStatus status = SecItemCopyMatching(query, &result);
	CFRelease(query);
	if (status != errSecSuccess) {
		return (int)status;
	}
	CFIndex count = CFDataGetLength((CFDataRef)result);
	void *copy = malloc(count > 0 ? (size_t)count : 1);
	if (copy == NULL) {
		CFRelease(result);
		return (int)errSecAllocate;
	}
	if (count > 0) {
		memcpy(copy, CFDataGetBytePtr((CFDataRef)result), (size_t)count);
	}
	CFRelease(result);
	*bytes = copy;
	*length = (long)count;
	return 0;
}

static int asspp_keychain_set(const char *service, const char *account, const void *bytes, long length) {
	CFMutableDictionaryRef query = asspp_keychain_query(service, account);
	CFDataRef data = CFDataCreate(NULL, (const UInt8 *)bytes, (CFIndex)length);
	CFMutableDictionaryRef changes = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	CFDictionarySetValue(changes, kSecValueData, data);
	CFDictionarySetValue(changes, kSecAttrAccessible, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly);
	OSStatus status = SecItemUpdate(query, changes);
	if (status == errSecItemNotFound) {
		CFDictionarySetValue(query, kSecValueData, data);
		CFDictionarySetValue(query, kSecAttrAccessible, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly);
		status = SecItemAdd(query, NULL);
	}
	CFRelease(changes);
	CFRelease(data);
	CFRelease(query);
	return (int)status;
}

// A NULL account deletes every item of the service.
static int asspp_keychain_delete(const char *service, const char *account) {
	CFMutableDictionaryRef query = asspp_keychain_query(service, account);
	OSStatus status = SecItemDelete(query);
	CFRelease(query);
	return status == errSecItemNotFound ? 0 : (int)status;
}
*/
import "C"

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"unsafe"

	"github.com/majd/ipatool/v2/pkg/appstore"
	"github.com/majd/ipatool/v2/pkg/keychain"
)

const (
	keychainServicePrefix = "io.github.tirls.AppStorm.IPATool."

	errSecSuccess      = 0
	errSecItemNotFound = -25300

	// ipatool saves the signed-in account under this key, password included.
	accountKeychainKey = "account"
)

// systemKeychain keeps one account's ipatool state (Store session, device
// provisioning, kbsync cache) in the iOS keychain. Items are readable after
// the first unlock, stay on this device and are deleted with the account.
type systemKeychain struct {
	service string
}

var _ keychain.Keychain = (*systemKeychain)(nil)

// keychainService names one account's items after its state directory, which
// is already keyed by the hashed email and device identifier.
func keychainService(directory string) string {
	return keychainServicePrefix + filepath.Base(directory)
}

func newSystemKeychain(directory string) (*systemKeychain, error) {
	ring := &systemKeychain{service: keychainService(directory)}
	if err := ring.importLegacyFile(filepath.Join(directory, "keychain.json")); err != nil {
		return nil, err
	}

	return ring, nil
}

// importLegacyFile moves the state that earlier versions kept in a JSON file
// into the keychain, then deletes the file. The file stays if the keychain
// refuses an item, so nothing is lost; the next session tries again.
func (k *systemKeychain) importLegacyFile(path string) error {
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}

	if err != nil {
		return fmt.Errorf("read legacy keychain state: %w", err)
	}

	values := map[string][]byte{}
	if err := json.Unmarshal(data, &values); err != nil {
		// A corrupt file only loses provisioning and cached kbsync state.
		return os.Remove(path)
	}

	for key, value := range values {
		if err := k.Set(key, value); err != nil {
			return err
		}
	}

	return os.Remove(path)
}

func (k *systemKeychain) Get(key string) ([]byte, error) {
	service, account := C.CString(k.service), C.CString(key)
	defer C.free(unsafe.Pointer(service))
	defer C.free(unsafe.Pointer(account))

	var bytes unsafe.Pointer

	var length C.long

	status := int(C.asspp_keychain_get(service, account, &bytes, &length))
	if status == errSecItemNotFound {
		// ipatool treats only fs.ErrNotExist / keyring.ErrKeyNotFound as "no saved
		// account"; any other error aborts a first login without a storefront header.
		return nil, fmt.Errorf("keychain item %q not found: %w", key, os.ErrNotExist)
	}

	if status != errSecSuccess {
		return nil, keychainError("read", key, status)
	}

	defer C.free(bytes)

	return C.GoBytes(bytes, C.int(length)), nil
}

func (k *systemKeychain) Set(key string, data []byte) error {
	if key == accountKeychainKey {
		data = withoutPassword(data)
	}

	service, account := C.CString(k.service), C.CString(key)
	defer C.free(unsafe.Pointer(service))
	defer C.free(unsafe.Pointer(account))

	bytes := C.CBytes(data)
	defer C.free(bytes)

	if status := int(C.asspp_keychain_set(service, account, bytes, C.long(len(data)))); status != errSecSuccess {
		return keychainError("write", key, status)
	}

	return nil
}

func (k *systemKeychain) Remove(key string) error {
	service, account := C.CString(k.service), C.CString(key)
	defer C.free(unsafe.Pointer(service))
	defer C.free(unsafe.Pointer(account))

	if status := int(C.asspp_keychain_delete(service, account)); status != errSecSuccess {
		return keychainError("delete", key, status)
	}

	return nil
}

// removeKeychainService deletes every item of one account's state.
func removeKeychainService(directory string) error {
	service := C.CString(keychainService(directory))
	defer C.free(unsafe.Pointer(service))

	if status := int(C.asspp_keychain_delete(service, nil)); status != errSecSuccess {
		return keychainError("delete", "*", status)
	}

	return nil
}

// withoutPassword drops the password ipatool stores with the account. Store
// requests use the password token; after it expires the user signs in again.
func withoutPassword(data []byte) []byte {
	var account appstore.Account
	if err := json.Unmarshal(data, &account); err != nil || account.Password == "" {
		return data
	}

	account.Password = ""

	scrubbed, err := json.Marshal(account)
	if err != nil {
		return data
	}

	return scrubbed
}

func keychainError(operation, key string, status int) error {
	return fmt.Errorf("keychain %s of %q failed (OSStatus %d)", operation, key, status)
}
