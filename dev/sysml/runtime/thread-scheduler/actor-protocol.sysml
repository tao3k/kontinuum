// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package GerbilActorProtocol {
    private import Kontinuum::YuanxuModule;

    part threadScheduler : YuanxuModule {
        doc /* runtime/thread-scheduler/interface.ss owns actor wake routing and
           worker scheduling. A carrier runs work on behalf of this protocol. */
    }
    part concurrency : YuanxuModule {
        doc /* runtime/concurrency/interface.ss owns one-shot transitions and
           nursery operations on the Gambit multicore substrate. */
    }
}
