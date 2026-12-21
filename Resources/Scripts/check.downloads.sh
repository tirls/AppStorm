#!/bin/bash
set -euo pipefail
download_repo_dir=$(cd "$(dirname "$0")/../.." && pwd)
download_check_dir=$(mktemp -d)
trap 'rm -rf "$download_check_dir"' EXIT
cd "$download_repo_dir"
swiftc AppStorm/Interface/Download/ArchiveContents.swift \
    AppStorm/Interface/Search/SearchPreference.swift \
    Resources/Tests/InterfaceStateChecks.swift -o "$download_check_dir/interface-state-checks"
"$download_check_dir/interface-state-checks"

swiftc AppStorm/Backend/AppStore/StoreProtocol.swift \
    AppStorm/Backend/AppStore/StoreDiagnostics.swift \
    AppStorm/Backend/AppStore/StoreDownloadProtocol.swift \
    Resources/Tests/DownloadProtocolChecks.swift -o "$download_check_dir/download-checks"
"$download_check_dir/download-checks"

swiftc AppStorm/Backend/Installer/PackageDelivery.swift \
    Resources/Tests/DeliveryChecks.swift -o "$download_check_dir/delivery-checks"
"$download_check_dir/delivery-checks"

swiftc AppStorm/Backend/AppStore/AccountSessions.swift \
    Resources/Tests/AccountChecks.swift -o "$download_check_dir/account-checks"
"$download_check_dir/account-checks"

swiftc AppStorm/Backend/AppStore/StoreProtocol.swift \
    AppStorm/Backend/Downloader/PackageState.swift \
    AppStorm/Backend/Downloader/DownloadTarget.swift \
    Resources/Tests/DownloadTargetChecks.swift -o "$download_check_dir/download-target-checks"
"$download_check_dir/download-target-checks"

swiftc AppStorm/Backend/AppStore/AccountSessions.swift \
    AppStorm/Backend/AppStore/StoreProtocol.swift \
    AppStorm/Backend/AppStore/StoreDownloadProtocol.swift \
    AppStorm/Backend/AppStore/IPAToolError.swift \
    AppStorm/Backend/AppStore/StoreIssue.swift \
    AppStorm/Backend/AppStore/LicenseRequest.swift \
    AppStorm/Backend/Downloader/PackageState.swift \
    AppStorm/Backend/Downloader/DownloadTarget.swift \
    Resources/Tests/LicenseChecks.swift -o "$download_check_dir/license-checks"
"$download_check_dir/license-checks"

swiftc AppStorm/Backend/AppStore/AccountSessions.swift \
    AppStorm/Backend/AppStore/VersionHistory.swift \
    Resources/Tests/HistoryChecks.swift -o "$download_check_dir/history-checks"
"$download_check_dir/history-checks"

swiftc AppStorm/Backend/AppStore/StoreProtocol.swift \
    AppStorm/Backend/AppStore/StoreDownloadProtocol.swift \
    AppStorm/Backend/Updates/UpdateCatalog.swift \
    Resources/Tests/CatalogChecks.swift -o "$download_check_dir/catalog-checks"
"$download_check_dir/catalog-checks"

swiftc AppStorm/Backend/AppStore/{StoreProtocol,StoreDownloadProtocol}.swift \
    AppStorm/Backend/Downloader/{PackageState,DownloadTarget}.swift \
    AppStorm/Backend/Updates/{UpdateCatalog,InstallationHistory}.swift \
    Resources/Tests/InstallationChecks.swift -o "$download_check_dir/installation-checks"
"$download_check_dir/installation-checks"

swiftc AppStorm/Backend/AppStore/{StoreProtocol,AccountSessions}.swift \
    AppStorm/Backend/Downloader/{PackageState,DownloadTarget,DownloadResolutions}.swift \
    Resources/Tests/ResolutionChecks.swift -o "$download_check_dir/resolution-checks"
"$download_check_dir/resolution-checks"

swiftc AppStorm/Backend/Downloader/TransferQueue.swift \
    Resources/Tests/TransferChecks.swift -o "$download_check_dir/transfer-checks"
"$download_check_dir/transfer-checks"

if [[ -n "${DIGGER_CHECKOUT:-}" ]]; then
    /usr/bin/python3 Resources/Tests/DiggerChecks.py "$DIGGER_CHECKOUT"
fi

/usr/bin/python3 Resources/Tests/LocalizationChecks.py \
    AppStorm/Backend/AppStore/LicenseRequest.swift \
    AppStorm/Interface/Download/DownloadView.swift \
    AppStorm/Backend/AppStore/StoreDownloadProtocol.swift \
    AppStorm/Interface/Download/InstallerView.swift \
    AppStorm/Backend/AppStore/StoreIssue.swift \
    AppStorm/Backend/AppStore/IPAToolError.swift \
    AppStorm/Interface/Search/ProductHistoryView.swift \
    AppStorm/Interface/Updates/UpdatesSection.swift \
    AppStorm/Interface/Updates/TrackedAppsView.swift
