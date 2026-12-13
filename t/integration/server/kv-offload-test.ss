;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Unit Tests for `runtime/residency/features/kv-tiering/offload.ss` and transparent
;;; re-export parity via `runtime/residency/features/kv-tiering/tiering.ss`:
;;;   - `sort-lru-candidates` strict ascending timestamp ordering
;;;   - Phase Q2 `sort-group-coherent-lru` (Lean Theorem 71): coldest shared
;;;     spine group first, contiguous grouping by `spine-hash > 0`, and
;;;     `'spine` strictly preceding sibling `'session` entries so one spill
;;;     sweep drops shared HBM refcounts to 0 with 0 duplicate DRAM copies
;;;   - Transparent re-export & stats reset parity via `runtime/residency/features/kv-tiering/tiering.ss`

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/offload
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering)

(export kv-offload-test)

(def (%mk-mock-ps (ts : :integer) (spine-hash : :integer))
  (make-pinned-session #f #f '#() 0 9999999 "pk" ts 4 spine-hash
                       #f (make-atomic-fxbox 0) #f 0 0
                       #f (make-atomic-fxbox 0) #f 0 0 #f
                       (default-kv-scope "pk")))

(def kv-offload-test
  (test-suite "server/kv-offload & kv-tiering modular split invariants"
    (test-case "sort-lru-candidates orders strictly ascending by last-access-ms"
      (let* ((a (vector 'session "s3" (%mk-mock-ps 300 0) 300))
             (b (vector 'session "s1" (%mk-mock-ps 100 0) 100))
             (c (vector 'spine   42   (%mk-mock-ps 200 42) 200))
             (sorted (sort-lru-candidates (list a b c))))
        (check (map (lambda (v) (vector-ref v 1)) sorted) => '("s1" 42 "s3"))
        (check (map (lambda (v) (vector-ref v 3)) sorted) => '(100 200 300))))

    (test-case "Phase Q2 sort-group-coherent-lru groups shared spines & puts spine before siblings (Lean Thm 71)"
      ;; Spine group 100 has spine@50 + sibling@250 -> group max = 250 (warmer than group 200!)
      ;; Spine group 200 has spine@120 + siblingA@150 + siblingB@110 -> group max = 150 (coldest group!)
      ;; Ungrouped solo session@180 sits cleanly between group 200 (150) and group 100 (250).
      (let* ((g1-sp  (vector 'spine   100 (%mk-mock-ps 50  100) 50))
             (g1-s1  (vector 'session "g1-a" (%mk-mock-ps 250 100) 250))
             (g2-s1  (vector 'session "g2-b" (%mk-mock-ps 150 200) 150))
             (g2-sp  (vector 'spine   200 (%mk-mock-ps 120 200) 120))
             (g2-s2  (vector 'session "g2-a" (%mk-mock-ps 110 200) 110))
             (solo   (vector 'session "solo" (%mk-mock-ps 180 0)   180))
             (sorted (sort-group-coherent-lru (list g1-s1 solo g2-s1 g1-sp g2-s2 g2-sp)))
             (keys   (map (lambda (v) (vector-ref v 1)) sorted))
             (kinds  (map (lambda (v) (vector-ref v 0)) sorted)))
        ;; Group 200 (max=150): spine 200 first, then g2-a (110), g2-b (150)
        ;; Solo (180)
        ;; Group 100 (max=250): spine 100 first, then g1-a (250)
        (check keys => '(200 "g2-a" "g2-b" "solo" 100 "g1-a"))
        (check kinds => '(spine session session session spine session))))

    (test-case "reset-kv-tiering-stats! resets offload & tiering counters cleanly"
      (reset-kv-tiering-stats!)
      (check (kv-offload-events-count) => 0)
      (check (kv-dram-evictions-count) => 0)
      (check (kv-offload-ms-total-val) => 0.0))))
