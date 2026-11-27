#!/bin/bash

# If you change the untracked Xcode project (ios/SampleApp.xcodeproj) and want to keep the change,
# run this script. It copies the project over ios/SampleApp.xcodeproj.tracked without the
# push-provider packages that scripts/setup_ios_project.rb adds, so the tracked project stays
# provider-neutral. Review the diff before committing.
#
# Use script: ./scripts/track_ios_project_changes.sh

set -e

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"
EXAMPLES_DIR="$(cd "$SCRIPTS_DIR/.." &>/dev/null && pwd)"

cd "$EXAMPLES_DIR"
bundle exec ruby scripts/setup_ios_project.rb --save-tracked
