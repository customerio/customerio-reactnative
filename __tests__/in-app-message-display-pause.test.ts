jest.mock('react-native', () => ({
  Platform: {
    OS: 'ios',
    select: (spec: { [key: string]: unknown }) =>
      spec.ios ?? spec.default ?? undefined,
  },
  TurboModuleRegistry: {
    get: jest.fn(() => null),
    getEnforcing: jest.fn(() => ({})),
  },
}));

jest.mock('../src/components', () => ({}));

jest.mock('../src/native-logger-listener', () => ({
  NativeLoggerListener: {
    warn: jest.fn(),
    initialize: jest.fn(),
    initNativeLogger: jest.fn(),
  },
}));

jest.mock('../src/specs/modules/NativeCustomerIOMessagingInApp', () => ({
  __esModule: true,
  default: { pauseMessageDisplay: jest.fn(), resumeMessageDisplay: jest.fn() },
}));

import { CustomerIO } from '../src/customerio-cdp';
import NativeInAppModule from '../src/specs/modules/NativeCustomerIOMessagingInApp';

describe('in-app message display pause', () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  it('pauses through the native module', () => {
    CustomerIO.inAppMessaging.pauseMessageDisplay();

    expect(NativeInAppModule.pauseMessageDisplay).toHaveBeenCalledTimes(1);
    expect(NativeInAppModule.resumeMessageDisplay).not.toHaveBeenCalled();
  });

  it('resumes through the native module', () => {
    CustomerIO.inAppMessaging.resumeMessageDisplay();

    expect(NativeInAppModule.resumeMessageDisplay).toHaveBeenCalledTimes(1);
    expect(NativeInAppModule.pauseMessageDisplay).not.toHaveBeenCalled();
  });
});
