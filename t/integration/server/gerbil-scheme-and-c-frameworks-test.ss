;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Integration & Bit-Exact Parity Suite (`ADR-0089`):
;;;   Gerbil-Scheme and C Frameworks Separation:
;;;     1. C Mechanism Framework 48B FNV-64 capability manifest & zero-policy law
;;;     2. Fail-closed tamper / non-zero policy rejection
;;;     3. Gerbil-Scheme Dynamic Framework per-worker zero-alloc slab isolation
;;;     4. Higher-order dynamic strategy stage composition & hot-swapping
;;;     5. Live `spec-cascade-propose-wave-fanout!` Chase-Lev Actor-Fanout `1W == 8W`
;;;        bit-exact deterministic parity across heterogeneous skewed waves

(import :std/test
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade)

(export gerbil-scheme-and-c-frameworks-test)

(def (%make-synth-history (seed : :fixnum) (len : :fixnum) (repeat-period : :fixnum)) => :s32vector
  (let ((v (make-s32vector len 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i len)
        (let ((tok (if (fx> repeat-period 0)
                     (fx+ 100 (fxmodulo (fx+ seed (fxmodulo i repeat-period)) 4096))
                     (fx+ 5000 (fxmodulo (fx+ (fx* i 17) (fx* seed 31)) 65536)))))
          (s32vector-set! v i tok))
        (lp (fx+ i 1))))
    v))

(def gerbil-scheme-and-c-frameworks-test
  (test-suite "ADR-0089 Gerbil-Scheme and C Frameworks Separation & Actor-Fanout Wave Cascade"
    (test-case "C Mechanism Framework FNV-64 capability manifest & zero-policy law"
      (let ((caps (query-substrate-caps)))
        (check (substrate-caps-valid? caps) => #t)
        (check (substrate-framework-boundary-admissible?) => #t)
        (check (substrate-caps-magic caps) => +substrate-fw-magic+)
        (check (substrate-caps-abi-version caps) => +substrate-fw-abi-version+)
        (check (substrate-caps-role-mask caps) => +substrate-role-allowed-mask+)
        (check (substrate-caps-policy-bits caps) => 0)
        (check (fx>= (substrate-caps-pool-threads caps) 1) => #t)
        (check (substrate-caps-k-tile-blks caps) => 16)
        (check (substrate-caps-r-panel-rows caps) => 32)
        (check (substrate-caps-deltanet-col-tile caps) => 16)
        (check (substrate-caps-has-isa? caps +cap-plan-bytecode+) => #t)
        (check (substrate-caps-has-isa? caps +cap-q4-4b32r+) => #t)
        (check (substrate-caps-has-isa? caps +cap-q8-4b4r+) => #t)
        (check (substrate-caps-has-isa? caps +cap-gqa-group4+) => #t)
        ;; Fail-closed role/policy rejection
        (check (substrate-role-admissible? 15 0) => #t)
        (check (substrate-role-admissible? 15 1) => #f)
        (check (substrate-role-admissible? 16 0) => #f)
        (check (substrate-role-admissible? 0 0) => #f)
        ;; Fail-closed digest tamper rejection
        (let ((tampered (make-substrate-caps
                          (substrate-caps-magic caps)
                          (substrate-caps-abi-version caps)
                          (substrate-caps-role-mask caps)
                          (substrate-caps-policy-bits caps)
                          (substrate-caps-isa-mask caps)
                          (substrate-caps-pool-threads caps)
                          (substrate-caps-k-tile-blks caps)
                          (substrate-caps-r-panel-rows caps)
                          (substrate-caps-deltanet-col-tile caps)
                          0
                          (bitwise-xor (substrate-caps-digest caps) 1))))
          (check (substrate-caps-valid? tampered) => #f))))

    (test-case "Per-worker zero-alloc slab isolation & fail-closed bounds"
      (let* ((spool (create-worker-slab-pool 4))
             (s0    (worker-slab-pool-ref spool 0))
             (s1    (worker-slab-pool-ref spool 1))
             (s2    (worker-slab-pool-ref spool 2))
             (s3    (worker-slab-pool-ref spool 3)))
        (check (worker-slab-pool-capacity spool) => 5)
        (check (eq? (cascade-worker-slab-tail4 s0) (cascade-worker-slab-tail4 s1)) => #f)
        (check (eq? (cascade-worker-slab-work-s32 s1) (cascade-worker-slab-work-s32 s2)) => #f)
        (check (eq? (cascade-worker-slab-vhist-s32 s2) (cascade-worker-slab-vhist-s32 s3)) => #f)
        (check-exception (worker-slab-pool-ref spool -1) true)
        (check-exception (worker-slab-pool-ref spool 5) true)))

    (test-case "Higher-order dynamic strategy stage composition & hot-swap in Scheme"
      (let* ((spool (create-worker-slab-pool 2))
             (slab0 (worker-slab-pool-ref spool 0))
             (s-hi  (make-dynamic-pipeline-stage 'copy-spec 30 (lambda (_sb _ctx) 4)))
             (s-off (make-dynamic-pipeline-stage 'disabled-plane 5 (lambda (_sb _ctx) 99) #f))
             (s-mid (make-dynamic-pipeline-stage 'memo-graft 20 (lambda (_sb ctx)
                                                                  (if (vector-ref ctx 0) 12 0))))
             (s-lo  (make-dynamic-pipeline-stage 'dfa-forced 10 (lambda (_sb ctx)
                                                                  (if (vector-ref ctx 1) 7 0))))
             (pipe  (compose-dynamic-stages (list s-hi s-off s-mid s-lo))))
        (check (vector-length pipe) => 3)
        (check (dynamic-stage-name (vector-ref pipe 0)) => 'dfa-forced)
        (check (dynamic-stage-name (vector-ref pipe 1)) => 'memo-graft)
        (check (dynamic-stage-name (vector-ref pipe 2)) => 'copy-spec)
        (check (run-dynamic-stage-chain pipe slab0 (vector #t #t)) => 7)
        (check (run-dynamic-stage-chain pipe slab0 (vector #t #f)) => 12)
        (check (run-dynamic-stage-chain pipe slab0 (vector #f #f)) => 4)))

    (test-case "Live Chase-Lev Actor-Fanout wave cascade 1W == 8W bit-exact parity & async overlap"
      (reset-spec-memo-index!)
      (let* ((R 16)
             (stride 65)
             (mdig 9912345)
             (qmode 1)
             ;; Seed wait-free seqlock memo-tree with committed trace matching even requests
             (seed-hist (%make-synth-history 7 32 16))
             (_rec (spec-cascade-record-committed! mdig qmode seed-hist 32))
             (jobs (make-vector R #f))
             (out1 (make-s32vector (fx* R stride) -9))
             (len1 (make-s32vector R -1))
             (out8 (make-s32vector (fx* R stride) -9))
             (len8 (make-s32vector R -1)))
        (let init ((i 0 :- :fixnum))
          (when (fx< i R)
            (let* ((hlen (if (fx= (fxmodulo i 4) 0) 4096 (fx+ 256 (fx* i 128))))
                   (h    (if (fx= (fxmodulo i 2) 0)
                           (%make-synth-history 7 hlen 16)
                           (%make-synth-history (fx+ 100 i) hlen 24))))
              (vector-set! jobs i (vector (string-append "req-" (number->string i)) #f -1 42 32 0 h hlen)))
            (init (fx+ i 1))))
        ;; Compare W=1 serial vs W=8 Chase-Lev Actor-Fanout parallel
        (check (spec-cascade-propose-wave-fanout! jobs #f #f 0 2 #f mdig qmode out1 len1 stride 1) => R)
        (check (spec-cascade-propose-wave-fanout! jobs #f #f 0 2 #f mdig qmode out8 len8 stride 8) => R)
        (check (fx> (spec-fanout-cascade-waves-count) 0) => #t)
        (let cmp ((i 0 :- :fixnum))
          (when (fx< i R)
            (let ((n1 (s32vector-ref len1 i))
                  (n8 (s32vector-ref len8 i)))
              (check n8 => n1)
              (check (fx> n8 0) => #t)
              (let ((base (fx* i stride)))
                (let ck ((k 0 :- :fixnum))
                  (when (fx< k n8)
                    (check (s32vector-ref out8 (fx+ base k))
                           => (s32vector-ref out1 (fx+ base k)))
                    (ck (fx+ k 1))))))
            (cmp (fx+ i 1))))
        ;; Verify non-blocking async wave overlap handle
        (let* ((spool (create-worker-slab-pool 4))
               (acc   (make-s32vector R 0))
               (h     (dynamic-wave-execute-async!
                        R spool
                        (lambda (_wid _slab idx)
                          (s32vector-set! acc idx (fx+ (fx* idx 3) 1)))
                        4 1))
               (done  (dynamic-wave-await! h)))
          (check (fx> done 0) => #t)
          (let chk ((k 0 :- :fixnum))
            (when (fx< k R)
              (check (s32vector-ref acc k) => (fx+ (fx* k 3) 1))
              (chk (fx+ k 1)))))))))
