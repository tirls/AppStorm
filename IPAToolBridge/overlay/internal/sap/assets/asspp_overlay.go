// Asspp overlay: copied into ipatool's internal/sap/assets by
// Resources/Scripts/build.ipatool.sh, which renames the original Load to
// loadUncached and remoteFile.readRange to readRangeDirect.
//
// It adds what Asspp's UI needs on top of ipatool's own reader: progress
// reporting (bytes actually transferred, counted at the HTTP range request),
// a status snapshot for the settings screen, and a memoized Load. ipatool
// already does read-ahead and caching for the restore image, so the overlay
// no longer changes how data is read.

package assets

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"
	"time"
)

// progressReportStep is how often (in transferred bytes) a progress line is
// logged during a first-time download.
const progressReportStep = 32 << 20

var (
	progressMu      sync.RWMutex
	progressHandler func(string)

	loadMu sync.Mutex
	loaded *Bundle

	// Read without loadMu so a status query never waits for a running Load.
	statusFetched     atomic.Int64
	statusRequests    atomic.Int64
	statusReported    atomic.Int64
	statusStarted     atomic.Int64 // unix nanoseconds of the running Load
	statusDownloading atomic.Bool
	statusLoaded      atomic.Bool
	statusFailure     atomic.Value // string
)

// SetProgressHandler receives human-readable progress for the first-time
// download of Apple components. Messages never contain account data.
func SetProgressHandler(handler func(string)) {
	progressMu.Lock()
	progressHandler = handler
	progressMu.Unlock()
}

func report(format string, arguments ...interface{}) {
	progressMu.RLock()
	handler := progressHandler
	progressMu.RUnlock()

	if handler != nil {
		handler(fmt.Sprintf(format, arguments...))
	}
}

// AssppStatus describes the Apple components for Asspp's settings screen.
type AssppStatus struct {
	Cached      bool   `json:"cached"`      // all files are on disk with the expected sizes
	Loaded      bool   `json:"loaded"`      // verified and in memory in this process
	Downloading bool   `json:"downloading"` // a Load is transferring data now
	Fetched     int64  `json:"fetched"`     // bytes transferred by the current or last Load
	CacheBytes  int64  `json:"cacheBytes"`  // size of the cached files on disk
	Error       string `json:"error,omitempty"`
}

// AssppStatusSnapshot reports progress and cache state. It checks file sizes
// only; Load still verifies every digest before the files are used.
func AssppStatusSnapshot() AssppStatus {
	status := AssppStatus{
		Loaded:      statusLoaded.Load(),
		Downloading: statusDownloading.Load(),
		Fetched:     statusFetched.Load(),
	}
	if failure, ok := statusFailure.Load().(string); ok {
		status.Error = failure
	}

	if directory, err := cacheDirectory(); err == nil {
		status.Cached = true
		for _, spec := range requiredFiles {
			info, err := os.Stat(filepath.Join(directory, spec.name))
			if err != nil || info.Size() != int64(spec.size) {
				status.Cached = false

				continue
			}
			status.CacheBytes += info.Size()
		}
	}

	return status
}

// Load returns the verified Apple components, downloading them on first use.
func Load(ctx context.Context) (Bundle, error) {
	loadMu.Lock()
	defer loadMu.Unlock()

	if loaded != nil {
		return *loaded, nil
	}

	started := time.Now()
	statusFetched.Store(0)
	statusRequests.Store(0)
	statusReported.Store(0)
	statusStarted.Store(started.UnixNano())
	statusFailure.Store("")
	report("Preparing Apple components")

	bundle, err := loadUncached(ctx)
	statusDownloading.Store(false)

	transferred := statusFetched.Load()
	if err != nil {
		statusFailure.Store(err.Error())
		report("Apple components failed after %s (%d MB in %d requests): %v",
			time.Since(started).Round(time.Second), transferred>>20, statusRequests.Load(), err)

		return Bundle{}, err
	}

	if transferred > 0 {
		report("Apple components ready in %s (%d MB in %d requests)",
			time.Since(started).Round(time.Second), transferred>>20, statusRequests.Load())
	} else {
		report("Apple components loaded from cache in %s", time.Since(started).Round(time.Second))
	}

	loaded = &bundle
	statusLoaded.Store(true)

	return bundle, nil
}

// readRange counts every byte ipatool transfers from the restore image.
func (r *remoteFile) readRange(data []byte, offset int64) (int, error) {
	count, err := r.readRangeDirect(data, offset)
	if count <= 0 {
		return count, err
	}

	total := statusFetched.Add(int64(count))
	statusRequests.Add(1)
	statusDownloading.Store(true)

	if reported := statusReported.Load(); total-reported >= progressReportStep &&
		statusReported.CompareAndSwap(reported, total) {
		elapsed := time.Since(time.Unix(0, statusStarted.Load())).Round(time.Second)
		report("Downloading Apple components: %d MB in %d requests (%s)", total>>20, statusRequests.Load(), elapsed)
	}

	return count, err
}
