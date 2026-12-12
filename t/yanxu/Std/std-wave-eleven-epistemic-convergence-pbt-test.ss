;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-11 Hygienic POO Property-Based, Complexity & End-to-End Integration Suite:
;;;   1. `Std.Algorithms` Engine #25 (`+diamond-suffix-salvage`, `DiamondWaveComposer.`):
;;;      POO contract, single-visit diamond linearization, strict zero-ULP gate,
;;;      O(N) scaling & hot-path microbenchmark.
;;;   2. `Std.Algorithms` Engine #26 (`+still-ring-slab`, `StillByteRingSlab.`):
;;;      Pure SRFI-230 immortal `still` `u8vector` ring FIFO + direct port I/O PBT,
;;;      O(1) constant-time complexity & hot-path benchmark.
;;;   3. End-to-End Zero-C11-FFI `ShortCircuitEmmu.` + `EpistemicSlabPackStore.` +
;;;      `Runtime.evidence` provenance seal + `Server.delimited-control` boot barrier:
;;;      - Pre-hydration boot barrier blocks `runtime-online?` (`REQ-EZPR-5`).
;;;      - Alternating A/B superblock crash recovery (`'after-pack`, `'after-manifest-tmp`).
;;;      - ASLR-safe canonical `(rule-id, guard-ir-digest)` closure re-binding & lock-free
;;;        flat `still` directory L0 hit (`0` mutex, `0` heap hash-table).
;;;      - Bit-rot superblock fallback to opposite intact generation & provenance drift reset.
;;;      - AOT tail-call morphism cascade + native SRFI-226 L2 fault suspension/resume.
;;;      - Symbolic-first routing & cold-novelty fast-bypass live inside `ShortCircuitEmmu.`.

(import :std/test
        (only-in :std/os/pid getpid)
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/std/algorithms/still-ring-slab
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/boot-barrier
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine
        :tao3k/kontinuum/dev/tools/perm-table-cartridge)

(export
  std-diamond-wave-composer-pbt-test
  std-still-byte-ring-slab-pbt-test
  std-wave-eleven-epistemic-convergence-pbt-test)

(def %w11-tmp-seq 0)

(def (%make-temp-dir tag)
  (set! %w11-tmp-seq (fx+ %w11-tmp-seq 1))
  (let ((dir (string-append "/tmp/kont-w11-" tag "-"
                            (number->string (getpid)) "-"
                            (number->string %w11-tmp-seq))))
    (create-directory* dir)
    dir))

(def (%rm-dir-files! dir)
  (when (file-exists? dir)
    (for-each
      (lambda (nm)
        (let ((p (path-expand nm dir)))
          (when (and (file-exists? p) (not (eq? (file-type p) 'directory)))
            (with-catch (lambda (_) #f) (lambda () (delete-file p))))))
      (directory-files dir))
    (with-catch (lambda (_) #f) (lambda () (delete-directory dir)))))

(def (%flip-file-byte! path off)
  (let* ((sz (file-info-size (file-info path #t)))
         (bv (make-u8vector sz 0)))
    (call-with-input-file path (lambda (p) (read-subu8vector bv 0 sz p)))
    (u8vector-set! bv off (bitwise-xor (u8vector-ref bv off) #xFF))
    (call-with-output-file (list path: path truncate: #t)
      (lambda (p) (write-subu8vector bv 0 sz p) (force-output p)))))

(def (%make-fwht5 a b c d e)
  (let ((v (make-u64vector 5 0)))
    (u64vector-set! v 0 a)
    (u64vector-set! v 1 b)
    (u64vector-set! v 2 c)
    (u64vector-set! v 3 d)
    (u64vector-set! v 4 (fxand e #xFFFF))
    v))

;; ── 1. Hygienic POO PBT + Complexity + Bench for `+diamond-suffix-salvage` ──
(define-algorithm-spec DiamondWaveComposerSpec. [AlgorithmVerificationSpec.]
  (engine: DiamondWaveComposer.)
  (feature: 'diamond-suffix-salvage)
  (zero-ulp?: #t)
  (properties
    (property "diamond-root-strictly-once" (spec)
      (trials: 16) (seed: 11041)
      ((_x (gen-fixnum-range 0 10)))
      (let ((ord (.call (.@ spec engine) .diamond-precedence-order)))
        (fx= (diamond-count-node-visits ord DiamondProposalBase.) 1)))
    (property "strict-zero-ulp-forbids-state-reuse" (spec)
      (trials: 60) (seed: 11042)
      ((anchor (gen-fixnum-range 0 256))
       (len    (gen-fixnum-range 2 16))
       (cos-i  (gen-fixnum-range 0 100)))
      (let* ((toks (let lp ((i 0) (acc '()))
                     (if (fx>= i len) (reverse acc) (lp (fx+ i 1) (cons (fx+ 10 i) acc)))))
             (hs   (capture-hot-suffix toks 0 999 anchor 1 1 2 (/ (exact->inexact cos-i) 100.0)))
             (plan (plan-hot-suffix-graft hs (fx+ anchor 2) 1024 8 #t #t 0.5)))
        (and (not (salvage-graft-plan-reuse-shifted-state? plan))
             (fx<= (length (salvage-graft-plan-tokens plan)) 8))))
    (property "wave-composition-respects-budget-and-dedup" (spec)
      (trials: 60) (seed: 11043)
      ((budget (gen-fixnum-range 1 12))
       (seed-a (gen-fixnum-range 1 50))
       (seed-b (gen-fixnum-range 1 50)))
      (let* ((hs  (capture-hot-suffix (list 1 seed-a (fx+ seed-a 1)) 0 99 10 1))
             (ctx (make-diamond-wave-context
                    wave-budget: budget
                    anchor-pos: 11
                    max-seq: 512
                    hot-suffix: hs
                    forced-skeleton-tokens: (list seed-a seed-b)
                    neural-tokens: (list seed-b (fx+ seed-b 1) (fx+ seed-b 2))
                    engram-tokens: (list (fx+ seed-b 3))))
             (res (.call (.@ spec engine) .compose-wave ctx))
             (wt  (.@ res wave-tokens))
             (ht  (make-hash-table-eq)))
        (and (fx<= (length wt) budget)
             (fx= (.@ res diamond-root-visits) 1)
             (not (.@ res reuse-shifted-state?))
             (let lp ((xs wt))
               (if (null? xs)
                 #t
                 (if (hash-key? ht (car xs))
                   #f
                   (begin (hash-put! ht (car xs) #t) (lp (cdr xs))))))))))
  (complexity
    (complexity-law "salvage-graft-linear-in-suffix-length" (spec)
      (class: 'O-linear)
      (sizes: (32 128 512 2048))
      (setup: (n)
        (let ((toks (let lp ((i 0) (acc '()))
                      (if (fx>= i (fx+ n 1)) acc (lp (fx+ i 1) (cons i acc))))))
          (capture-hot-suffix toks 0 999 0 1)))
      (op: (hs _n)
        (plan-hot-suffix-graft hs 1 8192 4096 #t #f 0.95))))
  (benchmarks
    (benchmark "compose-wave-hot" (spec)
      (iters: 2000) (samples: 5) (max-us-per-op: 150.0)
      (setup: ()
        (let ((hs (capture-hot-suffix '(10 111 112 113) 0 99 30 3)))
          (make-diamond-wave-context
            wave-budget: 8
            anchor-pos: 31
            max-seq: 512
            hot-suffix: hs
            forced-skeleton-tokens: '(401 402)
            neural-tokens: '(201 202 111)
            engram-tokens: '(501 502))))
      (op: (ctx)
        (.call (.@ spec engine) .compose-wave ctx)))))

(define-algorithm-test-suite std-diamond-wave-composer-pbt-test
  "Wave-11 DiamondWaveComposer POO PBT, Complexity & Benchmark Suite"
  DiamondWaveComposerSpec.)

;; ── 2. Hygienic POO PBT + Complexity + Bench for `+still-ring-slab` ─────────
(define-algorithm-spec StillByteRingSlabSpec. [AlgorithmVerificationSpec.]
  (engine: StillByteRingSlab.)
  (feature: 'still-ring-slab)
  (zero-ulp?: #t)
  (properties
    (property "fifo-exact-payload-and-flags-roundtrip" (spec)
      (trials: 60) (seed: 11051)
      ((len   (gen-fixnum-range 1 256))
       (flags (gen-fixnum-range 0 1024))
       (seed  (gen-fixnum-range 1 250)))
      (let* ((ring (still-byte-ring-create 16 284))
             (src  (make-u8vector len 0))
             (dst  (make-u8vector len 0)))
        (let lp ((i 0))
          (when (fx< i len)
            (u8vector-set! src i (fxand (fx+ seed (fx* i 13)) #xFF))
            (lp (fx+ i 1))))
        (and (still-byte-ring-try-enqueue-slice! ring src 0 len flags)
             (fx= (still-byte-ring-depth ring) 1)
             (let-values (((ok? rlen rflags) (still-byte-ring-try-dequeue-slice! ring dst 0)))
               (and ok?
                    (fx= rlen len)
                    (fx= rflags flags)
                    (fx= (still-byte-ring-depth ring) 0)
                    (equal? src dst))))))
    (property "ring-capacity-and-direct-port-io-exact" (spec)
      (trials: 40) (seed: 11052)
      ((len (gen-fixnum-range 4 128)))
      (let* ((ring  (still-byte-ring-create 4 284))
             (src   (make-u8vector len 73))
             (in-p  (open-input-u8vector src))
             (out-p (open-output-u8vector)))
        (let ((n (still-byte-ring-try-read-from-port! ring in-p len 15)))
          (let-values (((ok? wlen wflags) (still-byte-ring-try-write-to-port! ring out-p)))
            (and (fx= n len)
                 ok?
                 (fx= wlen len)
                 (fx= wflags 15)
                 (equal? (get-output-u8vector out-p) src)))))))
  (complexity
    (complexity-law "enqueue-dequeue-const-time-across-capacity" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (cap)
        (list (still-byte-ring-create cap 284)
              (make-u8vector 64 42)
              (make-u8vector 64 0)))
      (op: (st _cap)
        (let ((r (car st)) (s (cadr st)) (d (caddr st)))
          (still-byte-ring-try-enqueue-slice! r s 0 64 15)
          (still-byte-ring-try-dequeue-slice! r d 0)))))
  (benchmarks
    (benchmark "still-ring-enqueue-dequeue-hot" (spec)
      (iters: 4000) (samples: 5) (max-us-per-op: 50.0)
      (setup: ()
        (list (still-byte-ring-create 256 284)
              (make-u8vector 64 42)
              (make-u8vector 64 0)))
      (op: (st)
        (let ((r (car st)) (s (cadr st)) (d (caddr st)))
          (still-byte-ring-try-enqueue-slice! r s 0 64 15)
          (still-byte-ring-try-dequeue-slice! r d 0))))))

(define-algorithm-test-suite std-still-byte-ring-slab-pbt-test
  "Wave-11 StillByteRingSlab POO PBT, Complexity & Benchmark Suite"
  StillByteRingSlabSpec.)

;; ── 3. End-to-End Persistence, Boot Barrier, Zero-C11-FFI EMMU & Routing ────
(def std-wave-eleven-epistemic-convergence-pbt-test
  (test-suite "Wave-11 End-to-End Zero-C11-FFI EMMU, Persistence, Boot Barrier & Routing"
    (test-case "End-to-end ShortCircuitEmmu + Runtime.evidence seal + Server boot barrier + ASLR re-binding"
      (let* ((dir   (%make-temp-dir "e2e-boot"))
             (seal  (evidence-store-build-provenance-seal "qwen-dense" "gerbil-v1" "gambit-smp-abi-1" 7))
             (seal2 (evidence-store-build-provenance-seal "qwen-dense" "gerbil-v1" "gambit-smp-abi-1" 8))
             (fwht  (%make-fwht5 #x12345 #x6789A #xBCDEF #x11223 #x4455))
             (eva   (make-eva #xABCDE 77 #x1234 #xFF fwht 4 #f))
             (rule-id 4242)
             (guard-id 9999)
             (resolver (lambda (rid gid)
                         (and (fx= rid rule-id)
                              (fx= gid guard-id)
                              (lambda (ctx) (cons 'rebound-l0 ctx))))))
        (try
          (check (evidence-store-provenance-matches? seal seal) => #t)
          (check (evidence-store-provenance-matches? seal seal2) => #f)
          ;; Process 1: install L0 morphism with canonical `(rule-id, guard-ir)`, graduate, commit gen 1.
          (let ((emmu1 (make-short-circuit-emmu-instance "mod-w11" 64)))
            (check (.call emmu1 slab-ready?) => #f)
            (check (.call emmu1 runtime-online?) => #f)
            ;; Boot barrier MUST refuse online transition before hydration!
            (check (.call emmu1 boot-online!) => #f)
            (check (epistemic-boot-barrier-ready? emmu1) => #f)
            (.call emmu1 install-l0! 5 eva (lambda (ctx) (cons 'proc1-l0 ctx)) #f 12 rule-id guard-id)
            (check (.call emmu1 confirm-hit! 5) => #f)
            (check (.call emmu1 confirm-hit! 5) => #f)
            (check (.call emmu1 confirm-hit! 5) => #t)
            (let ((c1 (epistemic-boot-barrier-commit-slab! emmu1 dir seal)))
              (check (slab-commit-result-committed? c1) => #t)
              (check (slab-commit-result-generation c1) => 1))
            ;; Simulate SIGKILL crashes on gen 2 & gen 3: must NOT damage durable gen 1!
            (let ((c-pack (epistemic-boot-barrier-commit-slab! emmu1 dir seal 'after-pack))
                  (c-tmp  (epistemic-boot-barrier-commit-slab! emmu1 dir seal 'after-manifest-tmp)))
              (check (slab-commit-result-committed? c-pack) => #f)
              (check (slab-commit-result-committed? c-tmp) => #f))
            ;; Clean gen 4 commit advances past orphan staged packs (`REQ-EZPR-5`)!
            (let ((c4 (epistemic-boot-barrier-commit-slab! emmu1 dir seal)))
              (check (slab-commit-result-committed? c4) => #t)
              (check (fx> (slab-commit-result-generation c4) 1) => #t)))

          ;; Process 2 (fresh instance, distinct closures): boot barrier hydrates max gen & re-binds L0!
          (let* ((emmu2 (make-short-circuit-emmu-instance "mod-w11" 64))
                 (boot  (epistemic-boot-barrier-hydrate-and-open! emmu2 dir seal resolver)))
            (check (.@ boot pre-hydration-blocked?) => #t)
            (check (.@ boot slab-ready?) => #t)
            (check (.@ boot runtime-online?) => #t)
            (check (epistemic-boot-barrier-ready? emmu2) => #t)
            (check (.@ boot hydrated-from-disk?) => #t)
            (check (fx> (.@ boot generation) 1) => #t)
            (check (.@ boot rebound-closures) => 1)
            (let-values (((lvl slot fn) (.call emmu2 translate eva)))
              (check (.@ lvl level-name) => 'l0-morphism-tlb)
              (check slot => 5)
              (check (fn 'ok-probe) => '(rebound-l0 . ok-probe))))

          ;; Process 3: corrupt latest even superblock (`superblock_a.bin`) -> atomic fallback to intact odd gen 1!
          (%flip-file-byte! (epistemic-slab-superblock-path dir +superblock-slot-even+) 100)
          (let* ((emmu3 (make-short-circuit-emmu-instance "mod-w11" 64))
                 (boot3 (epistemic-boot-barrier-hydrate-and-open! emmu3 dir seal resolver)))
            (check (.@ boot3 hydrated-from-disk?) => #t)
            (check (.@ boot3 generation) => 1)
            (check (.@ boot3 fallback-used?) => #t)
            (check (fx>= (.@ boot3 rejected-corrupt) 1) => #t)
            (let-values (((lvl _slot fn) (.call emmu3 translate eva)))
              (check (.@ lvl level-name) => 'l0-morphism-tlb)
              (check (fn 'fallback-probe) => '(rebound-l0 . fallback-probe))))

          ;; Process 4: provenance epoch drift (`seal2`) -> clean gen = 0 cold boot, zero stale morphisms!
          (let* ((emmu4 (make-short-circuit-emmu-instance "mod-w11" 64))
                 (boot4 (epistemic-boot-barrier-hydrate-and-open! emmu4 dir seal2 resolver)))
            (check (.@ boot4 slab-ready?) => #t)
            (check (.@ boot4 runtime-online?) => #t)
            (check (.@ boot4 hydrated-from-disk?) => #f)
            (check (.@ boot4 generation) => 0)
            (check (fx>= (.@ boot4 rejected-stale) 1) => #t)
            (check (.@ boot4 rebound-closures) => 0))

          (finally (%rm-dir-files! dir)))))

    (test-case "ShortCircuitEmmu live symbolic-first routing, cold-novelty bypass & panel folding"
      (let ((emmu (make-short-circuit-emmu-instance "mod-route" 32)))
        (check (.call emmu route-symbolic-first 0 4 #t #t 90) => 'pcore-zero-dram)
        (check (.call emmu route-symbolic-first 0 4 #f #f 0)  => 'pcore-zero-dram)
        (check (.call emmu route-symbolic-first 1 8 #t #t 85) => 'closed-set-narrow-panel)
        (check (.call emmu route-symbolic-first 1 8 #f #f 5)  => 'cold-novelty-l3-bypass)
        (check (.call emmu disjoint-panel-foldable? #b0011 #b0100 #b1000 #b10000 1) => #t)
        (check (.call emmu disjoint-panel-foldable? #b0011 #b0100 #b0100 #b10000 1) => #f)
        (check (.call emmu disjoint-panel-foldable? #b0011 #b0100 #b1000 #b10000 2) => #f)))

    (test-case "Zero-C11-FFI EMMU: AOT tail-call cascade + SRFI-226 L2 fault suspension/resume + still ring I/O"
      (let* ((emmu (make-short-circuit-emmu-instance "mod-srfi" 32))
             (fwht (%make-fwht5 #x111 #x222 #x333 #x444 #x555))
             (eva1 (make-eva #x1001 1 1 #xFF fwht 4 #f))
             (eva3 (make-eva #x1003 3 1 #xFF fwht 4 #f))
             (fault-log '()))
        (.call emmu install-l0! 1 eva1 (lambda (x) (fx+ x 10)))
        ;; Slot 2 intentionally left revoked (%emmu-deopt-sentinel) to trigger SRFI-226 L2 fault!
        (.call emmu install-l0! 3 eva3 (lambda (x) (fx* x 2)))
        (let ((res (.call emmu with-fault-prompt
                     (lambda () (.call emmu tail-cascade '(1 2 3) 5))
                     (lambda (ev)
                       (let ((slot (cadr ev))
                             (acc  (caddr ev))
                             (rk   (cadddr ev)))
                         (set! fault-log (cons (cons slot acc) fault-log))
                         (rk (fx+ acc 5)))))))
          (check res => 40)
          (check fault-log => '((2 . 15))))
        ;; Pre-allocated immortal still u8vector ring direct port I/O on ShortCircuitEmmu.
        (let* ((payload (u8vector 15 0 1 2 3 4 5 6 7 8))
               (in-p    (open-input-u8vector payload))
               (out-p   (open-output-u8vector))
               (dst     (make-u8vector 10 0)))
          (check (.call emmu recv-port-into-ring! in-p 10 15) => 10)
          (let-values (((ok? n flg) (.call emmu dequeue-rx-frame! dst 0)))
            (check ok? => #t)
            (check n => 10)
            (check flg => 15)
            (check dst => payload))
          (check (.call emmu enqueue-tx-frame! payload 0 10 15) => #t)
          (let-values (((ok? n flg) (.call emmu send-ring-to-port! out-p)))
            (check ok? => #t)
            (check n => 10)
            (check flg => 15)
            (check (get-output-u8vector out-p) => payload)))))

    (test-case "Full Closed-Loop Live Serving Plane: ___PERM DFA + L0/Elevator/VSync + SRFI-226 + Coordinator + Cold-Boot Zero-GPU"
      (let* ((dir     (%make-temp-dir "closed-loop"))
             (dfa-out (path-expand "live_dfa.o1" dir))
             (fwht    (%make-fwht5 #xAAAA #xBBBB #xCCCC #xDDDD #x1234))
             (eva     (make-eva #x77777 19 #x303 #xFF fwht 0 #f))
             (rid     7001)
             (gid     8002)
             (resolver (lambda (r g)
                         (and (fx= r rid) (fx= g gid)
                              (lambda (x) (cons 'cold-rebound x))))))
        (try
          ;; 1. Compile & mount real pointer-free `___PERM` `.o1` CSR DFA cartridge (accepts bytes "OK" = 79, 75)
          (let* ((offs (u32vector 0 1 2 2))
                 (syms (u32vector 79 75))
                 (tgts (u32vector 1 2))
                 (acc  (u64vector 4))
                 (_rep (build-perm-dfa-cartridge 12345 3 offs syms tgts acc dfa-out))
                 (cart (load-perm-table-cartridge dfa-out))
                 (tbls (perm-table-cartridge-tables cart))
                 (pdfa (byte-dfa-mount-perm-csr
                         3
                         (cdr (assq 'state-offsets tbls))
                         (cdr (assq 'edge-symbols tbls))
                         (cdr (assq 'edge-targets tbls))
                         (cdr (assq 'accept-bitset tbls))))
                 (sp1  (epistemic-serving-plane-create "srv-loop" dir "qwen-m" "gram-ok" "abi-fanout" 64)))
            (epistemic-serving-plane-mount-perm-dfa! sp1 pdfa)
            ;; 2. Pre-boot request MUST be rejected by REQ-EZPR-5 Boot Barrier!
            (let ((pre (epistemic-serving-plane-handle! sp1 1 eva 'hello)))
              (check (.@ pre status) => 'boot-barrier-not-ready)
              (check (.@ pre admitted?) => #f))
            ;; 3. Boot cold (gen 0 -> online)
            (let ((b1 (epistemic-serving-plane-boot! sp1 1 resolver)))
              (check (.@ b1 pre-hydration-blocked?) => #t)
              (check (epistemic-serving-plane-online? sp1) => #t))
            ;; 4. Invalid byte sequence rejected by zero-copy `___PERM` DFA before GPU!
            (let ((bad (epistemic-serving-plane-handle! sp1 1 eva 'bad #t 0 1200 0 0 (u8vector 79 88))))
              (check (.@ bad status) => 'perm-dfa-rejected))
            ;; 5. Cold L2 fault resolved via 3-Trigger Fault Elevator -> installs L0 morphism at slot 9!
            (let* ((ok-bytes (u8vector 79 75))
                   (tx-buf   (u8vector 1 2 3 4))
                   (r0 (epistemic-serving-plane-handle!
                         sp1 1 eva 'q0 #t 100 1200 0 1 ok-bytes 9
                         (lambda (_e p)
                           (values (cons 'l2-solved p)
                                   (lambda (x) (cons 'l0-fast x))
                                   rid gid))
                         tx-buf 250)))
              (check (.@ r0 status) => 'l2-elevator-resolved)
              (check (.@ r0 gpu-invoked?) => #t)
              (check (.@ r0 value) => '(l2-solved . q0))
              ;; 6. Next 19 requests hit lock-free flat `still` L0 TLB with 0 GPU submits (`NSR >= 0.90`!)
              (let lp ((k 0))
                (when (fx< k 19)
                  (let ((rk (epistemic-serving-plane-handle!
                              sp1 1 eva k #t 200 1200 0 0 ok-bytes 9 #f tx-buf 250)))
                    (check (.@ rk status) => 'l0-short-circuit)
                    (check (.@ rk gpu-invoked?) => #f)
                    (check (.@ rk value) => (cons 'l0-fast k))
                    (when (fx= k 2) (check (.@ rk graduated?) => #t)))
                  (lp (fx+ k 1)))))
            ;; 7. 120Hz VSync FrameQuantumBank denies background L2 burst under host pressure!
            (epistemic-serving-plane-reset-vsync-frame! sp1 2 0 1)
            (let* ((cold-eva (make-eva #x99999 33 #x404 #xFF fwht 0 #f))
                   (r-bg (epistemic-serving-plane-handle!
                           sp1 2 cold-eva 'bg #f 300 1200 0 1 (u8vector 79 75))))
              (check (.@ r-bg status) => 'vsync-deferred)
              (check (.@ r-bg admitted?) => #f))
            ;; 8. AOT tail-call cascade + SRFI-226 L2 suspension gated by FrameQuantumBank
            (epistemic-serving-plane-reset-vsync-frame! sp1 3 0 0)
            (let-values (((st val)
                          (epistemic-serving-plane-cascade!
                            sp1 '(9 10) 'seed #t 1000
                            (lambda (_slot acc) (cons 'srfi-resumed acc)))))
              (check st => 'ok)
              (check val => '(srfi-resumed l0-fast . seed)))
            ;; 9. Zero-GC direct port flush + ingest on immortal `still` `u8vector` rings
            (let ((out-p (open-output-u8vector)))
              (let-values (((ok? wlen flg) (epistemic-serving-plane-flush-port! sp1 out-p)))
                (check ok? => #t)
                (check wlen => 4)
                (check flg => 3)
                (check (get-output-u8vector out-p) => (u8vector 1 2 3 4))))
            (let ((in-p (open-input-u8vector (u8vector 9 8 7 6))))
              (check (epistemic-serving-plane-ingest-port! sp1 in-p 4 7) => 4))
            ;; 10. Verify post-bandwidth metrics (`NSR >= 0.85`, `VCV > 0`, `gpu-submits == 2`)
            (let ((m1 (epistemic-serving-plane-metrics sp1 1.0)))
              (check (.@ m1 online?) => #t)
              (check (>= (.@ m1 nsr-ratio) 0.85) => #t)
              (check (> (.@ m1 vcv-bits-per-sec) 0.0) => #t)
              (check (.@ m1 srfi-suspensions) => 1)
              (check (>= (.@ m1 vsync-denied) 1) => #t)
              (check (>= (.@ m1 dfa-accepted) 20) => #t)
              (check (.@ m1 dfa-rejected) => 1))
            ;; 11. Lock-step Milestone Seal + Subsumption GC + Durable A/B Slab Commit
            (let ((sc (epistemic-serving-plane-seal-checkpoint! sp1 #t 2048 '() 'none)))
              (check (.@ sc sealed?) => #t)
              (check (slab-commit-result-committed? (.@ sc commit)) => #t)
              ;; 12. Fresh Process 2 Serving Plane cold-boots at new lock-step epoch -> 1st request L0 hit (`0` GPU)!
              (let* ((ep-new (.@ sc epoch))
                     (sp2    (epistemic-serving-plane-create "srv-loop" dir "qwen-m" "gram-ok" "abi-fanout" 64))
                     (b2     (epistemic-serving-plane-boot! sp2 ep-new resolver)))
                (epistemic-serving-plane-mount-perm-dfa! sp2 pdfa)
                (check (.@ b2 hydrated-from-disk?) => #t)
                (check (.@ b2 rebound-closures) => 1)
                (let ((r-cold (epistemic-serving-plane-handle!
                                sp2 1 eva 'after-reboot #t 500 1200 0 0 (u8vector 79 75))))
                  (check (.@ r-cold status) => 'l0-short-circuit)
                  (check (.@ r-cold gpu-invoked?) => #f)
                  (check (.@ r-cold value) => '(cold-rebound . after-reboot)))
                (let ((m2 (epistemic-serving-plane-metrics sp2 1.0)))
                  (check (.@ m2 gpu-submits) => 0)
                  (check (.@ m2 nsr-ratio) => 1.0))
                ;; 13. Dead-branch excision immediately revokes speculative L0 slot to fail-closed sentinel!
                (let ((ex (lh-coord-epistemic-excise-and-revoke!
                            (epistemic-serving-plane-coord sp2)
                            (epistemic-serving-plane-emmu sp2)
                            '(9))))
                  (check (.@ ex revoked) => 1)
                  (let-values (((lvl _s _f) (.call (epistemic-serving-plane-emmu sp2) translate eva)))
                    (check (.@ lvl level-name) => 'l2-epistemic-fault))))))
          (finally (%rm-dir-files! dir)))))))
