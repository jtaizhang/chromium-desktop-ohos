/*
 * Copyright (c) 2023-2025 Haitai FangYuan Co., Ltd.
 * Redistribution and use in source and binary forms, with or without modification,
 * are permitted provided that the following conditions are met:
 *
 * 1. Redistributions of source code must retain the above copyright notice, this list of
 *    conditions and the following disclaimer.
 *
 * 2. Redistributions in binary form must reproduce the above copyright notice, this list
 *    of conditions and the following disclaimer in the documentation and/or other materials
 *    provided with the distribution.
 *
 * 3. Neither the name of the copyright holder nor the names of its contributors may be used
 *    to endorse or promote products derived from this software without specific prior written
 *    permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
 * "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
 * THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR
 * CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
 * EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
 * PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS;
 * OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
 * WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR
 * OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF
 * ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

import { inject, injectable } from 'inversify';
import { BaseAdapter } from '../common/BaseAdapter';
import LogUtil from '../utils/LogUtil';
import LogMethod from '../common/LogDecorator';
import { BusinessError } from '@ohos.base';
import window from '@ohos.window';
import { ContextAdapter } from './ContextAdapter';

const TAG: string = 'RunningLock';

class WindowLock {
  readonly target: window.Window;
  requests: number = 0;
  updates: Promise<void> = Promise.resolve();

  constructor(target: window.Window) {
    this.target = target;
  }
}

@injectable()
export class RunningLockAdapter extends BaseAdapter {
  private ctxAdapter: ContextAdapter;
  private held: Map<number, WindowLock> = new Map();

  constructor(@inject(ContextAdapter) ctxAdapter: ContextAdapter) {
    super();
    this.ctxAdapter = ctxAdapter;
  }

  @LogMethod
  start() {
    this.keepScreenOn(true);
  }

  @LogMethod
  stop() {
    this.keepScreenOn(false);
  }

  acquire(): number {
    const target = this.ctxAdapter.getActiveProxy().getWindow();
    if (!target) {
      return -1;
    }
    let id: number;
    try {
      id = target.getWindowProperties().id;
    } catch (err) {
      LogUtil.error(TAG, `Wake lock window is unavailable: ${(err as BusinessError).code}`);
      return -1;
    }
    let lock = this.held.get(id);
    if (!lock) {
      lock = new WindowLock(target);
      this.held.set(id, lock);
    }
    if (++lock.requests === 1) {
      this.setHeld(id, lock, true);
    }
    return id;
  }

  release(id: number): void {
    const lock = this.held.get(id);
    if (lock && lock.requests > 0 && --lock.requests === 0) {
      this.setHeld(id, lock, false);
    }
  }

  private setHeld(id: number, lock: WindowLock, enabled: boolean): void {
    // Preserve ordering when a new video starts while the previous one stops.
    lock.updates = lock.updates.then(async () => {
      if (this.held.get(id) !== lock || (lock.requests > 0) !== enabled) {
        return;
      }
      try {
        await lock.target.setWindowKeepScreenOn(enabled);
      } catch (err) {
        LogUtil.error(TAG, `Keep screen on (${enabled}) for window ${id}: ${(err as BusinessError).code}`);
      } finally {
        if (!enabled && lock.requests === 0 && this.held.get(id) === lock) {
          this.held.delete(id);
        }
      }
    });
  }

  private keepScreenOn(isKeepScreenOn: boolean) {
    window.getLastWindow(this.ctxAdapter.getActiveContext()).then((data) => {
      try {
        data.setWindowKeepScreenOn(isKeepScreenOn, (err: BusinessError) => {
          const errCode: number = err.code;
          if (errCode) {
            LogUtil.error(TAG, 'Failed to set the screen on. Cause: ' + JSON.stringify(err));
            return;
          }
        });
      } catch (exception) {
        LogUtil.error(TAG, 'Failed to set the screen on. Cause: ' + JSON.stringify(exception));
      }
    }).catch((err: BusinessError) => {
      LogUtil.error(TAG, 'Failed to obtain the top window. Cause: ' + JSON.stringify(err));
    });
  }
}
