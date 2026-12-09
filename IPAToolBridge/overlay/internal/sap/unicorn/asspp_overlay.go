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
// default, signed in on iOS. Keep that default on iOS only.

package unicorn

import "runtime"

func configureEngine(engine *Engine) error {
	if runtime.GOOS == "ios" {
		return nil
	}

	return configureEngineBounded(engine)
}
