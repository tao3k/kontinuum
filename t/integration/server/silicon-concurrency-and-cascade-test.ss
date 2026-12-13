;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests for Round 13:
;;;   - M3a: `csrc/include/platform/` topology probe (Apple M-series 128B cacheline,
;;;     16 KiB VM page, 2x4 P-core L2 clusters + E-cores), asymmetric lane worker
;;;     budgeting, and live Mach thread QoS assignment.
;;;   - M1 (`H19b`): Wait-free Boehm C11 seqlock + 16x128B cacheline-padded stat
;;;     stripes under 8-thread heavy concurrent read/write/wraparound storm
;;;     (zero torn 63-token snapshots + exact stripe sum conservation).
;;;   - M2 (`H21`): Proof-carrying `Byte-DFA x H19` single-wave draft compaction
;;;     (`W <= 63`, zero forced-token rejection, exact `0-ULP` greedy parity).
;;;   - H22: Unified 4-stage actor request cascade (ADR-0075 cluster closeout:
;;;     `H17 -> H19 -> H14b/H20a -> H15 -> local-exec`).
;;;
;;; Grounded in `SingleHostSiliconConcurrencyAndCascadeSafety.lean` (10/10)
;;; and CBMC `silicon-concurrency-and-cascade-c11/harness.c` (0/127, 8/8 mutants).

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/request-cascade/single-flight-forest
        :tao3k/kontinuum/runtime/residency/features/request-cascade/spec-memo-tree
        :tao3k/kontinuum/runtime/residency/features/silicon-concurrency/topology
        :tao3k/kontinuum/runtime/residency/features/request-cascade/cascade)

(export silicon-concurrency-and-cascade-test)

(def (%al al k (d #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%make-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fx+ base i)))))

(def silicon-concurrency-and-cascade-test
  (test-suite "M1/M2/M3a Single-Host Silicon Concurrency & H22 Cluster Cascade Closeout"

    (test-case "M3a csrc/include/platform/ topology probe, L2 cluster clamp & Mach QoS"
      (let* ((topo (probe-silicon-topology))
             (al   (silicon-topology->alist topo))
             (plat (%al al 'platform))
             (p    (%al al 'p-cores))
             (e    (%al al 'e-cores))
             (tot  (%al al 'total-cores))
             (cl   (%al al 'cacheline-bytes))
             (pg   (%al al 'page-bytes))
             (pl2c (%al al 'p-cpus-per-l2))
             (pl2b (%al al 'p-l2-bytes)))
        (check (> tot 0) => #t)
        (check (> p 0) => #t)
        (check (<= p tot) => #t)
        (check (or (equal? plat "apple-silicon-macos") (equal? plat "posix-generic")) => #t)
        (when (equal? plat "apple-silicon-macos")
          (check cl => 128)
          (check pg => 16384)
          (check (fx+ p e) => tot))
        ;; Alignment rounding
        (check (silicon-align-cacheline topo 1) => cl)
        (check (silicon-align-cacheline topo cl) => cl)
        (check (silicon-align-cacheline topo (fx+ cl 1)) => (fx* cl 2))
        (check (silicon-align-vm-page topo 1) => pg)
        (check (silicon-align-vm-page topo (fx+ pg 1)) => (fx* pg 2))
        ;; Lane budgeting on real probed silicon
        (let ((w-small (silicon-choose-workers topo 'hot-p-core (fx* pl2c 2) (fxmin 1048576 pl2b)))
              (w-big   (silicon-choose-workers topo 'hot-p-core 64 (* 64 1048576)))
              (w-bg    (silicon-choose-workers topo 'bg-e-core 64 1048576))
              (w-all   (silicon-choose-workers topo 'all-async 64 1048576)))
          (check (<= w-small pl2c) => #t)
          (check w-big => p)
          (check w-bg => (if (fx> e 0) e 1))
          (check w-all => (fx+ p e)))
        ;; Synthetic M2 Pro (2x4 P-cores 16MiB L2 + 4 E-cores 4MiB L2) exact assertions
        (let ((m2 (u64vector 12 8 4 4 4 128 16384 16777216 4194304 131072 65536 34359738368)))
          (check (silicon-choose-lane-workers-u64 m2 +lane-hot-p-core+ 8 4194304) => 4)
          (check (silicon-choose-lane-workers-u64 m2 +lane-hot-p-core+ 16 67108864) => 8)
          (check (silicon-choose-lane-workers-u64 m2 +lane-hot-p-core+ 12 67108864) => 8)
          (check (silicon-choose-lane-workers-u64 m2 +lane-bg-e-core+ 12 1048576) => 4)
          (check (silicon-choose-lane-workers-u64 m2 +lane-all-async+ 16 1048576) => 12))
        ;; Live Mach QoS setting on dedicated spawned threads (apple-silicon-macos)
        (when (equal? plat "apple-silicon-macos")
          (let* ((th-hot (spawn/name 'qos-hot
                           (lambda ()
                             (let ((ok (silicon-pin-hot-p-core!)))
                               (cons ok (silicon-current-qos-class))))))
                 (rh     (thread-join! th-hot))
                 (th-bg  (spawn/name 'qos-bg
                           (lambda ()
                             (let* ((ok (silicon-pin-bg-e-core!))
                                    (qc (silicon-current-qos-class)))
                               ;; Restore Gambit VP OS thread QoS so sibling tests stay fast.
                               (silicon-pin-all-async!)
                               (cons ok qc)))))
                 (rb     (thread-join! th-bg)))
            (check (car rh) => #t)
            (check (car rb) => #t)
            (check (> (cdr rh) (cdr rb)) => #t)))))

    (test-case "M1 (H19b) wait-free Boehm seqlock tear-free RW storm & 128B stripe conservation"
      (let ((idx (open-spec-memo-index! cap-traces: 32 max-trace-len: 128))
            (md  #x35b0001300000001)
            (go-b (make-atomic-fxbox 0))
            (torn (make-atomic-fxbox 0))
            (r-ok (make-atomic-fxbox 0)))
        (dynamic-wind void
          (lambda ()
            ;; Seed 16 traces sharing NO ambiguous offset; every trace satisfies tok[i] == tok[0] + i!
            (do ((s 0 (fx+ s 1))) ((fx= s 16))
              (spec-memo-record! idx md 4 1 (fx+ 10 s) (%make-seq (fx* s 200) 100)))
            ;; 6 concurrent readers x 4000 lookups + 2 concurrent writers overwriting ring (wraparound!)
            (let ((ths (let lp ((k 0) (acc '()))
                         (if (fx= k 8) acc
                             (lp (fx+ k 1)
                                 (cons (spawn/name (list 'seq-rw k)
                                         (lambda ()
                                           (let sp ()
                                             (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                               (thread-yield!) (sp)))
                                           (if (fx< k 6)
                                             (let ((tl (u32vector 10 11 12 13))
                                                   (ov (make-u32vector 63 0))
                                                   (lh 0))
                                               (do ((i 0 (fx+ i 1))) ((fx= i 4000))
                                                 (let-values (((g _o) (spec-memo-graft! idx md 4 tl 63 ov)))
                                                   (when (fx> g 0)
                                                     (set! lh (fx+ lh 1))
                                                     ;; Every single grafted token MUST be tear-free contiguous!
                                                     (let ((t0 (u32vector-ref ov 0)))
                                                       (when (not (fx= t0 14))
                                                         (atomic-fxbox-fetch-add! torn 1 (memory-order relaxed)))
                                                       (do ((j 1 (fx+ j 1))) ((fx= j g))
                                                         (unless (fx= (u32vector-ref ov j) (fx+ t0 j))
                                                           (atomic-fxbox-fetch-add! torn 1 (memory-order relaxed))))))))
                                               (atomic-fxbox-fetch-add! r-ok lh (memory-order relaxed)))
                                             (do ((i 0 (fx+ i 1))) ((fx= i 80))
                                               ;; Alternate re-recording anchor [10..13] and unrelated wraparound traces
                                               (if (fx= (fxmodulo i 4) 0)
                                                 (spec-memo-record! idx md 4 1 (fx+ 100 i) (%make-seq 0 100))
                                                 (spec-memo-record! idx md 4 2 (fx+ 100 i)
                                                                    (%make-seq (fx+ 20000 (fx* k 8000) (fx* i 100)) 100)))))))
                                       acc))))))
              (atomic-fxbox-set! go-b 1 (memory-order release))
              (for-each thread-join! ths)
              (check (atomic-fxbox-ref torn (memory-order acquire)) => 0)
              (let ((st (spec-memo-stats idx))
                    (observed-hits (atomic-fxbox-ref r-ok (memory-order acquire))))
                ;; Exact 16-stripe sum conservation: 6 x 4000 == 24000 lookups!
                (check (%al st 'lookups) => 24000)
                (check (%al st 'hits) => observed-hits)
                (check (> (%al st 'tokens-grafted) 0) => #t))))
          (lambda () (close-spec-memo-index! idx)))))

    (test-case "M2 (H21) Byte-DFA x H19 single-wave draft compaction & 0-ULP parity"
      (let ((forced (%make-seq 100 15))
            (memo   (%make-seq 500 48))
            (ow     (make-u32vector 63 0))
            (m4     (make-u64vector 4 0)))
        (let-values (((wl fc mc fmask wv)
                      (h21-compact-draft-wave forced memo out-wave: ow meta4: m4)))
          (check wl => 63)
          (check fc => 15)
          (check mc => 48)
          (check fmask => (fx- (fxarithmetic-shift 1 15) 1))
          (check (eq? wv ow) => #t)
          (check (u32vector-ref wv 0) => 100)
          (check (u32vector-ref wv 14) => 114)
          (check (u32vector-ref wv 15) => 500)
          (check (u32vector-ref wv 62) => 547)
          ;; Valid Byte-DFA forced prefix matches target[0..14], memo diverges at index 29
          (let ((tgt (make-u32vector 64 0)))
            (do ((i 0 (fx+ i 1))) ((fx= i 63))
              (u32vector-set! tgt i (u32vector-ref wv i)))
            (u32vector-set! tgt 29 9999)
            (u32vector-set! tgt 63 7777)
            (let-values (((acc emitted) (h21-verify-compacted-wave wv wl tgt)))
              (check acc => 29)
              (check (>= acc fc) => #t)
              (check (u32vector-length emitted) => 30)
              (do ((i 0 (fx+ i 1))) ((fx= i 30))
                (check (u32vector-ref emitted i) => (u32vector-ref tgt i)))))))
      ;; Cap overflow test: 40 forced + 40 memo with max-w=99 MUST clamp to 63 (40+23)!
      (let-values (((wl2 fc2 mc2 _fm2 _wv2)
                    (h21-compact-draft-wave (%make-seq 1 40) (%make-seq 200 40) max-w: 99)))
        (check wl2 => 63)
        (check fc2 => 40)
        (check mc2 => 23)))

    (test-case "H22 unified 4-stage actor request cascade (ADR-0075 cluster closeout)"
      ;; Pure precedence law: H17 (1) > H19 (2) > H14b (3, >=512) > H15 (4, >=2) > local (0)
      (check (select-cluster-cascade-stage sf-eligible?: #t sf-hit?: #t memo-avail: 63
                                           prompt-tokens: 131072 peer-match-blocks: 256
                                           victim-queue-depth: 8)
             => 'single-flight)
      (check (select-cluster-cascade-stage sf-eligible?: #f sf-hit?: #t memo-avail: 16
                                           prompt-tokens: 131072 peer-match-blocks: 256
                                           victim-queue-depth: 8)
             => 'memo-graft)
      (check (select-cluster-cascade-stage prompt-tokens: 1024 peer-match-blocks: 32
                                           victim-queue-depth: 8)
             => 'prefix-route)
      ;; Short prompt (< 512) skips Stage 3 -> Stage 4 if queue >= 2, else local-exec
      (check (select-cluster-cascade-stage prompt-tokens: 256 peer-match-blocks: 4
                                           victim-queue-depth: 3)
             => 'branch-steal)
      (check (select-cluster-cascade-stage prompt-tokens: 256 peer-match-blocks: 4
                                           victim-queue-depth: 1)
             => 'local-exec)
      ;; Declarative plan attaches H20a sink KV paging strictly respecting Audit0ULP
      (let* ((pa (cluster-cascade-plan prompt-tokens: 131072 total-kv-pages: 2048
                                       peer-match-blocks: 192 audit-0ulp?: #t))
             (pf (cluster-cascade-plan prompt-tokens: 131072 total-kv-pages: 2048
                                       peer-match-blocks: 192 audit-0ulp?: #f)))
        (check (%al pa 'opcode) => 12)
        (check (%al (%al pa 'kv-paging) 'middle-quant) => 0)
        (check (%al (%al pf 'kv-paging) 'middle-quant) => 1980))
      ;; Live end-to-end single-host cascade dispatch (H17 -> H19+H21 -> H14b -> H15 -> local)
      (let ((f (new-single-flight-forest max-memo: 32))
            (idx (open-spec-memo-index! cap-traces: 16 max-trace-len: 128))
            (k32 (single-flight-compute-key (make-u8vector 32 #x77) 1 2 4 fact-kt: 50))
            (md #x26b00001)
            (tail (u32vector 10 11 12 13)))
        (dynamic-wind void
          (lambda ()
            (single-flight-run! f k32 1 50 (lambda () 'cached-think-result))
            (spec-memo-record! idx md 4 1 50 (%make-seq 0 100))
            ;; Stage 1 hit
            (let-values (((s1 v1) (cluster-cascade-dispatch-local! f idx k32 md 4 tail)))
              (check s1 => 'single-flight)
              (check v1 => 'cached-think-result))
            ;; Opaque bypasses Stage 1 -> Stage 2 fused H21 (4 forced + 59 memo = 63!)
            (let-values (((s2 v2) (cluster-cascade-dispatch-local!
                                    f idx k32 md 4 tail
                                    forced-u32: (u32vector 901 902 903 904)
                                    opaque-top?: #t)))
              (check s2 => 'memo-graft)
              (check (vector-ref v2 0) => 63)
              (check (vector-ref v2 1) => 4)
              (check (vector-ref v2 2) => 59))
            ;; Miss Stage 1 & 2 -> Stage 3 prefix-route
            (let-values (((s3 _v3) (cluster-cascade-dispatch-local!
                                     f idx #f md 4 (u32vector 9 9 9 9)
                                     prompt-tokens: 2048 total-kv-pages: 2048
                                     peer-match-blocks: 128)))
              (check s3 => 'prefix-route))
            ;; Miss Stage 1..3 -> Stage 4 branch-steal
            (let-values (((s4 _v4) (cluster-cascade-dispatch-local!
                                     f idx #f md 4 (u32vector 9 9 9 9)
                                     victim-queue-depth: 4)))
              (check s4 => 'branch-steal))
            ;; Fallback -> local-exec
            (let-values (((s0 _v0) (cluster-cascade-dispatch-local!
                                     f idx #f md 4 (u32vector 9 9 9 9))))
              (check s0 => 'local-exec)))
          (lambda () (close-spec-memo-index! idx)))))))
