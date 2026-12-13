// Asspp overlay: copied into ipatool's internal/sap/unicorn by
// Resources/Scripts/build.ipatool.sh, which renames the original
// configureEngine to configureEngineBounded.
//
// ipatool e4b0aae bounds Unicorn's translation buffer to 4 MB on every
// platform, so Unicorn flushes translated blocks whenever the buffer fills.
// Asspp runs Unicorn's TCI interpreter on iOS (no JIT there), and with the
// bounded buffer the first sign-in crashed with SIGSEGV inside
// Engine.StartBounded during ADI provisioning (ModernADI.EndProvisioning).
// The revision before that commit, which left the buffer at Unicorn's
// default (1 GB), signed in on iOS, so iOS keeps a large buffer.
//
// iOS also caps an app's virtual address space. When Unicorn cannot map its
// buffer it prints "Could not allocate dynamic translator buffer" and calls
// exit(1), closing App Storm during sign-in. Every live engine holds its own
// buffer, so iOS asks for the largest buffer that can be mapped right now,
// from Unicorn's default down to a floor that sign-in does not fill.

package unicorn

import (
	"fmt"
	"runtime"
	"syscall"
)

const (
	iosTranslationBufferMax = 1 << 30
	iosTranslationBufferMin = 64 << 20
)

func configureEngine(engine *Engine) error {
	if runtime.GOOS != "ios" {
		return configureEngineBounded(engine)
	}

	control := uint32(ucCtlTCGBufferSize |
		ucCtlArgumentCount<<26 |
		ucCtlIOWrite<<30)
	if err := engine.err(engine.api.ctl(engine.handle, control, iosTranslationBufferSize())); err != nil {
		return fmt.Errorf("configure Unicorn translation buffer: %w", err)
	}

	return nil
}

// iosTranslationBufferSize probes with a throwaway mapping of the same kind
// Unicorn makes (anonymous, private, read-write under TCI) and releases it
// before Unicorn maps the buffer during engine initialization.
func iosTranslationBufferSize() uint32 {
	for size := iosTranslationBufferMax; size > iosTranslationBufferMin; size /= 2 {
		region, err := syscall.Mmap(-1, 0, size, syscall.PROT_READ|syscall.PROT_WRITE, syscall.MAP_ANON|syscall.MAP_PRIVATE)
		if err != nil {
			continue
		}

		_ = syscall.Munmap(region)

		return uint32(size)
	}

	return iosTranslationBufferMin
}
