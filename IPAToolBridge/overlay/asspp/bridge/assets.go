package main

import (
	"context"

	"github.com/majd/ipatool/v2/internal/sap/assets"
)

// handleAssetsStatus reports the Apple components' cache and download state.
// Asspp polls it about once a second while its settings or sign-in screen is
// visible, so it only stats files and never waits for a running download.
func handleAssetsStatus(context.Context, []byte) (interface{}, error) {
	return assets.AssppStatusSnapshot(), nil
}

// ipatoolRevision is set at build time by Resources/Scripts/build.ipatool.sh
// (-ldflags -X main.ipatoolRevision=...).
var ipatoolRevision = "unknown"

// handleAbout reports the linked ipatool revision for Asspp's About section.
func handleAbout(context.Context, []byte) (interface{}, error) {
	return struct {
		IPAToolRevision string `json:"ipatoolRevision"`
	}{ipatoolRevision}, nil
}

// handlePrepareAssets downloads and verifies the Apple components ahead of the
// first sign-in. It returns at once when they are already loaded.
func handlePrepareAssets(ctx context.Context, _ []byte) (interface{}, error) {
	if _, err := assets.Load(ctx); err != nil {
		return nil, err
	}

	return struct{}{}, nil
}
