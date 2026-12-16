#!/usr/bin/env bats
# Offline comparison with tests/core-update.sh. No installation or network.
@test "manual check clears a previous update after a partial download" {
    set -o pipefail
    source "$BATS_TEST_DIRNAME/../../../../modules/core/self_update.sh"
    REPO_OWNER=fixture REPO_NAME=HAST REPO_BRANCH=main VERSION=v0.008
    log() { :; }
    curl() {
        case "${!#}" in
            https://api.github.com/repos/fixture/HAST/commits/main) printf '%040d\n' 1 ;;
            https://raw.githubusercontent.com/fixture/HAST/*/hast.sh)
                printf '%s\n' 'readonly PROJECT_NAME="HAST"' 'readonly VERSION="v0.009"'
                return "$transfer_status" ;;
            *) return 2 ;;
        esac
    }
    transfer_status=0
    check_for_updates manual
    [ "$UPDATE_AVAILABLE" = 1 ]
    [ "$LATEST_VERSION" = v0.009 ]
    [ -n "$LATEST_SHA" ]
    transfer_status=18
    if check_for_updates manual; then
        echo 'Accepted an incomplete download'
        return 1
    fi
    [ "$UPDATE_AVAILABLE" = 0 ]
    [ -z "$LATEST_SHA" ]
    [ -z "$LATEST_VERSION" ]
    [ -n "$UPDATE_ERROR" ]
}
