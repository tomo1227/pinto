.DEFAULT_GOAL := build

CONFIGURATION ?= Debug
DERIVED_DATA_PATH ?= .build/Xcode
TEST_DESTINATION ?= platform=iOS Simulator,name=iPhone 18 Pro Max,OS=latest

XCODE_FLAGS = -project Pinto.xcodeproj -scheme Pinto \
	-configuration "$(CONFIGURATION)" -derivedDataPath "$(DERIVED_DATA_PATH)" \
	CODE_SIGNING_ALLOWED=NO
SWIFT_PATHS = Pinto PintoTests

.PHONY: build build-test test test-ios test-prebuilt lint complex format fmt apm_ci apm_audit

build:
	xcodebuild $(XCODE_FLAGS) -destination 'generic/platform=iOS' build

build-test:
	xcodebuild $(XCODE_FLAGS) -destination '$(TEST_DESTINATION)' \
		build-for-testing

test: test-ios

test-ios:
	xcodebuild $(XCODE_FLAGS) -destination '$(TEST_DESTINATION)' \
		-parallel-testing-enabled NO -test-timeouts-enabled YES \
		-maximum-test-execution-time-allowance 120 \
		-only-testing:PintoTests test

test-prebuilt:
	xcodebuild $(XCODE_FLAGS) -destination '$(TEST_DESTINATION)' \
		-parallel-testing-enabled NO -test-timeouts-enabled YES \
		-maximum-test-execution-time-allowance 120 \
		-only-testing:PintoTests test-without-building

lint:
	xcrun swift-format lint --strict --recursive $(SWIFT_PATHS)

complex:
	swiftlint lint --config .swiftlint.yml $(SWIFT_PATHS)

fmt format:
	xcrun swift-format format --in-place --recursive $(SWIFT_PATHS)

apm_ci:
	apm install --policy ./apm-policy.yml --frozen

apm_audit:
	apm audit --ci --policy ./apm-policy.yml
