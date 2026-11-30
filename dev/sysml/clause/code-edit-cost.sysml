// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CodeEditCost {
    private import ScalarValues::*;
    private import EditKvPages::TailRowsToCopy;

    enum def Edit00Path {
        enum vllmLive;
        enum vllmPageLookup;
        enum sglangLive;
        enum sglangPageLookup;
        enum sglangTokenPageLookup;
        enum kontinuumExclusive;
        enum kontinuumProtected;
    }
    calc def Edit00KvLedger {
        doc /* Result is (entry replay rows, entry KV payload bytes copied, cut KV bytes passed through the mover, accepted rows replayed at cut). Width four and six fed positions are illustrative. SGLang is the single-request seven-node NGRAM CUDA tiled path, one straight chain, three valid rows. Source-level payload counts one direction, independent of physical memory traffic. Kontinuum rows specify the proposed contract. */
        in path : Edit00Path;
        in kvRowBytes : Integer;
        return : Integer[4] ordered nonunique;
        attribute pageLookup : Boolean = path == Edit00Path::vllmPageLookup or path == Edit00Path::sglangPageLookup;
        attribute tiledMover : Boolean = path == Edit00Path::sglangLive or path == Edit00Path::sglangPageLookup
            or path == Edit00Path::sglangTokenPageLookup;
        attribute hitEnd : Integer = if pageLookup ? 4 else 6;
        attribute copyRows : Integer = TailRowsToCopy(6, 4, 2, path == Edit00Path::kontinuumProtected);
        (6 - hitEnd, copyRows * kvRowBytes, (if tiledMover ? 7 else 0) * kvRowBytes, 0)
    }
    calc def Edit00SourceComparison {
        return : Boolean;
        attribute rowBytes : Integer = 28 * 2 * 4 * 128 * 2;
        Edit00KvLedger(Edit00Path::vllmLive, rowBytes) == (0,0,0,0) and
            Edit00KvLedger(Edit00Path::vllmPageLookup, rowBytes) == (2,0,0,0) and
            Edit00KvLedger(Edit00Path::sglangLive, rowBytes) == (0,0,401408,0) and
            Edit00KvLedger(Edit00Path::sglangPageLookup, rowBytes) == (2,0,401408,0) and
            Edit00KvLedger(Edit00Path::sglangTokenPageLookup, rowBytes) == (0,0,401408,0) and
            Edit00KvLedger(Edit00Path::kontinuumExclusive, rowBytes) == (0,0,0,0) and
            Edit00KvLedger(Edit00Path::kontinuumProtected, rowBytes) == (0,114688,0,0)
    }
}
