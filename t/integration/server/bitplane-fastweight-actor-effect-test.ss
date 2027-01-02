;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Integration, Adversarial CEGCD, Live Quint Trace-Refinement,
;;; Actor-Fanout `-:p8`, Microbench & Declarative PBT Suite for Wave F:
;;;   - Progressive Multi-Plane (MSB -> Lazy Parked LSB) Zero-ULP Decoding,
;;;   - MoE Top-K Expert Interval Pruning & Local Input-Conditioned Depth-Exit,
;;;   - Homoiconic Online Symbolic Fast-Weights Distillation (Lane-B Nursery,
;;;     Two-Sample Anti-Unification, SelfEvolvingVerifier Conservative Refinement,
;;;     and Partial Fast-Weight -> Wave E Space-Like M-Cone Handoff),
;;;   - Zero-TOCTOU Parked LSB Continuation DRED Invalidation,
;;;   - Live HTTP Fast-Path Integration & 128B `still`-slab Prometheus Exposition.

(import :std/test
        :std/io
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/store
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/effects
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
        :tao3k/kontinuum/server/wire/epistemic-wire-codec
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler
        :tao3k/kontinuum/server/http-plane/metrics-routes)

(export bitplane-fw-bitplane-fastweight-actor-effect-test
        bitplane-fw-spec-test)

(def (%str-find (hay : :string) (needle : :string)) => :fixnum
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
      ((fx= nlen 0) 0)
      ((fx> nlen hlen) -1)
      (else
       (let lp ((i 0))
         (cond
           ((fx> (fx+ i nlen) hlen) -1)
           ((let cmp ((j 0))
              (cond
                ((fx>= j nlen) #t)
                ((char=? (string-ref hay (fx+ i j)) (string-ref needle j)) (cmp (fx+ j 1)))
                (else #f)))
            i)
           (else (lp (fx+ i 1)))))))))

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (fx>= (%str-find hay needle) 0))

(def (%read-file-lines (path : :string)) => :list
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (reverse acc)
            (lp (cons ln acc))))))))

(def (%strip-scheme-comment (ln : :string)) => :string
  (let ((n (string-length ln)))
    (let lp ((i 0) (in-str? #f) (esc? #f))
      (cond
        ((fx>= i n) ln)
        (in-str?
         (let ((c (string-ref ln i)))
           (cond
             (esc? (lp (fx+ i 1) #t #f))
             ((char=? c #\\) (lp (fx+ i 1) #t #t))
             ((char=? c #\") (lp (fx+ i 1) #f #f))
             (else (lp (fx+ i 1) #t #f)))))
        ((char=? (string-ref ln i) #\") (lp (fx+ i 1) #t #f))
        ((char=? (string-ref ln i) #\;) (substring ln 0 i))
        (else (lp (fx+ i 1) #f #f))))))

(defstruct wf-mem-sse-writer
  ((chunks-box : :t))
  final: #t)

(implement Writer wf-mem-sse-writer
  (write
    (lambda (self buf start end)
      (let ((n (fx- end start)))
        (when (fx> n 0)
          (let ((sub (make-u8vector n 0)))
            (subu8vector-move! buf start end sub 0)
            (set-box! (wf-mem-sse-writer-chunks-box self)
                      (cons (utf8->string sub) (unbox (wf-mem-sse-writer-chunks-box self))))))
        n)))
  (close (lambda (_self) (void))))

(def (%make-capture-sse-emitter)
  (let* ((chunks (box '()))
         (bw (open-buffered-writer (Writer (make-wf-mem-sse-writer chunks)))))
    (let-values (((em-if em-raw) (make-sse-span-emitter-iface bw 0)))
      (values em-if em-raw
              (lambda ()
                (BufferedWriter-flush bw)
                (apply string-append (reverse (unbox chunks))))))))

(def (%make-mixed-progressive-decoder (msb-mask : :fixnum)
                                      (lsb-batch-calls-b : :t)
                                      (lsb-slots-served-b : :t))
  ;; Slot i has MSB-separated margin if bit i of `msb-mask` is 1, else ambiguous MSB!
  (make-closure-progressive-bitplane-decoder-iface
    (lambda (req-id step-idx _phash)
      (let* ((sep? (not (fx= (fxand msb-mask (fxarithmetic-shift-left 1 step-idx)) 0)))
             (top  (if sep? 1600 540))
             (run  (if sep? 400  500))
             (err  100))
        (make-msb-plane-probe
          req-id step-idx (fx+ 100 step-idx) (fx+ 200 step-idx)
          top run err 2048 2048
          (string-append "[M" (number->string step-idx) "]"))))
    (lambda (reqs)
      (atomic-fxbox-fetch-add! lsb-batch-calls-b 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! lsb-slots-served-b (length reqs) (memory-order relaxed))
      (map (lambda (r)
             (let* ((lr (:- r lsb-upgrade-request))
                    (si (lsb-upgrade-request-step-idx lr)))
               (make-lsb-upgrade-result
                 (lsb-upgrade-request-req-id lr) si (fx+ 300 si) 60 -40
                 (string-append "[L" (number->string si) "]")
                 2048 'ok)))
           reqs))))

(def (%make-mcone-batched-actuator (vals : :vector) (calls-b : :t))
  (make-closure-batched-wave-actuator-iface
    (lambda (hids _svecs _slens _dvecs _dlens _cmasks bn _mflags)
      (atomic-fxbox-fetch-add! calls-b 1 (memory-order relaxed))
      (let ((rv (make-vector bn #f)))
        (let lp ((i 0))
          (when (fx< i bn)
            (let* ((hid (s32vector-ref hids i))
                   (tid (if (fx< hid (vector-length vals)) (fx+ 10 hid) 10)))
              (vector-set! rv i (vector 0 tid 5 #t 1400 200 100)))
            (lp (fx+ i 1))))
        (vector rv (fx* bn 1024) bn bn)))))

;; Declarative `Std.Testing` algorithm spec for PBT + live Quint refinement + O-const + Microbench
(define-algorithm-spec WaveFBitPlaneFastWeightSpec. [AlgorithmVerificationSpec.]
  (engine: BitPlaneFastWeightEngine.)
  (feature: 'bitplane-fastweight-actor-effect-kernel)

  (properties
    (property "bitplane-fw-actor-effect-satisfies-live-quint-refinement-and-zero-ulp" (spec)
      (trials: 48)
      (seed: 20261209)
      ((nslots   (gen-fixnum-range 1 4))
       (msb-mask (gen-fixnum-range 0 15))
       (dred-r   (gen-fixnum-range 0 4))
       (fw-mode  (gen-fixnum-range 0 2)))
      (let* ((dred?    (fx= dred-r 0))
             (sup      (start-bitplane-fw-kernel-supervisor!))
             (lsb-c    (make-atomic-fxbox 0))
             (lsb-s    (make-atomic-fxbox 0)))
        (unwind-protect
          (begin
            (when (fx= fw-mode 1)
              (let-values (((lits slots)
                            (compile-fastweight-pattern "emit {{VAR:k:ident}}")))
                (bitplane-fw-supervisor-distill-rule!
                  sup
                  (make-symbolic-fast-weight-rule
                    "pbt-fw" 'coding-edit lits slots "val={{BIND:k}}"
                    -1 1 2 1 1 0 (make-atomic-fxbox 0))
                  1 2 #t)))
            (let-values (((em-if em-raw _get) (%make-capture-sse-emitter)))
              (let* ((prompt (if (fx= fw-mode 1) "emit ok_sym" "cold prompt novel"))
                     (all-ambig? (fx= (fxand msb-mask (fx- (fxarithmetic-shift-left 1 nslots) 1)) 0))
                     (hook (and dred? all-ambig? (not (fx= fw-mode 1))
                                (lambda (_slots)
                                  (bitplane-fw-supervisor-trigger-dred-invalidation! sup 2))))
                     (dec (%make-mixed-progressive-decoder msb-mask lsb-c lsb-s))
                     (treq (make-bitplane-fw-turn-request
                             "pbt-req" "qwen4-35b" #t prompt 'coding-edit
                             nslots 8 2 100 18 100
                             em-if dec #f (lambda (_tid) "")
                             (s64vector 256 1000 1000 1) #f hook))
                     (rcpt (serve-bitplane-fw-turn-via-actor! sup treq)))
                (and (bitplane-fw-turn-receipt-refinement-ok? rcpt)
                     (null? (bitplane-fw-turn-receipt-refinement-violations rcpt))
                     (bitplane-fw-turn-receipt-lease-conserved? rcpt)
                     (fx= (bitplane-fw-turn-receipt-lsb-wasted rcpt) 0)
                     (cond
                       ((fx= fw-mode 1)
                        (and (eq? (bitplane-fw-turn-receipt-status rcpt) 'ok-fastweight)
                             (fx= (bitplane-fw-turn-receipt-gpu-waves-executed rcpt) 0)
                             (string=? (bitplane-fw-turn-receipt-output-text rcpt) "val=ok_sym")
                             (fx= (sse-emitter-done-count em-raw) 1)))
                       ((and dred? all-ambig?)
                        (and (eq? (bitplane-fw-turn-receipt-status rcpt) 'aborted-dred)
                             (fx= (atomic-fxbox-ref lsb-c (memory-order acquire)) 0)
                             (fx= (sse-emitter-done-count em-raw) 0)))
                       (else
                        (and (eq? (bitplane-fw-turn-receipt-status rcpt) 'ok-progressive)
                             (fx<= (atomic-fxbox-ref lsb-c (memory-order acquire)) 1)
                             (fx= (sse-emitter-done-count em-raw) 1))))))))
          (stop-bitplane-fw-kernel-supervisor! sup)))))

  (complexity
    (law "tail-bitplane-fw-effect-and-msb-oracle-is-O-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n)
        (make-msb-plane-probe "o" 0 1 2 1800 300 100 2048 2048 "x"))
      (op: (p _n)
        (with-tail-bitplane-fw-effects
          (lambda (_r) #f)
          (lambda (r) (select-bitplane-precision-fast
                        BitPlaneFastWeightEngine. ProgressiveColdRegime.
                        (ef-msb-interval-req-probe r)))
          (lambda (_r) (make-moe-prune-decision #t 8 2 6 1500 100))
          (lambda (_r) (make-local-depth-exit-decision #t 18 32 14 700 100 100 #t))
          (lambda ()
            (let lp ((i 0) (acc 0))
              (if (fx>= i 128)
                acc
                (begin
                  (perform-certify-msb-interval! (:- p msb-plane-probe) 'progressive-cold-novelty)
                  (lp (fx+ i 1) (fx+ acc 1))))))))))

  (benchmarks
    (benchmark "tail-bitplane-fw-msb-oracle-zero-capture" (spec)
      (iters: 300)
      (warmup: 30)
      (samples: 3)
      (setup: ()
        (make-msb-plane-probe "b" 0 1 2 1800 300 100 2048 2048 "x"))
      (op: (p)
        (with-tail-bitplane-fw-effects
          (lambda (_r) #f)
          (lambda (r) (select-bitplane-precision-fast
                        BitPlaneFastWeightEngine. ProgressiveColdRegime.
                        (ef-msb-interval-req-probe r)))
          (lambda (_r) (make-moe-prune-decision #t 8 2 6 1500 100))
          (lambda (_r) (make-local-depth-exit-decision #t 18 32 14 700 100 100 #t))
          (lambda ()
            (let lp ((i 0) (acc 0))
              (if (fx>= i 32)
                acc
                (begin
                  (perform-certify-msb-interval! (:- p msb-plane-probe) 'progressive-cold-novelty)
                  (lp (fx+ i 1) (fx+ acc 1)))))))))))

(define-algorithm-test-suite bitplane-fw-spec-test
  "Wave F Progressive Bit-Plane, MoE/Local Exit & Online Symbolic Fast-Weights `Std.Testing` Spec"
  WaveFBitPlaneFastWeightSpec.)

(def bitplane-fw-bitplane-fastweight-actor-effect-test
  (test-suite "Wave F: Progressive Bit-Plane 0-ULP, MoE/Local Exit & Online Symbolic Fast-Weights Actor-Effect Kernel"

    (test-case "1. Static Architectural Hygiene (<=800L, 0 Any, 0 ObjectContract., 0 .cc, 0 C/FFI, 0 ADR)"
      (let ((new-files
             '("runtime/epistemic-collapse/features/bitplane-fastweight/mop.ss"
               "runtime/epistemic-collapse/features/bitplane-fastweight/store.ss"
               "runtime/residency/features/bitplane-fastweight-actors/effects.ss"
               "runtime/residency/features/bitplane-fastweight-actors/actor.ss"))
            (wired-files
             '("server/http-plane/metrics-routes.ss")))
        (for-each
          (lambda (f)
            (let ((lines (%read-file-lines f)))
              (check (fx<= (length lines) 800) => #t)
              (for-each
                (lambda (raw-ln)
                  (let ((code (%strip-scheme-comment raw-ln)))
                    (check (%str-contains? code "ObjectContract.") => #f)
                    (check (%str-contains? code "(.cc ") => #f)
                    (check (%str-contains? code "begin-ffi") => #f)
                    (check (%str-contains? code "c-lambda") => #f)
                    (when (member f new-files)
                      (check (%str-contains? raw-ln "ADR-") => #f))))
                lines)))
          (append new-files wired-files))))

    (test-case "2. Compile-Time Certified Wave F Effect Manifests across all 4 KUse Modes"
      (check (eq? (cdr (assq 'dispatch-kind +tail-bitplane-fw-effects-manifest+)) 'tail) => #t)
      (let ((ops (cdr (assq 'modes +tail-bitplane-fw-effects-manifest+))))
        (check (eq? (cdr (assq 'probe-fast-weight ops)) 'tail-resumptive) => #t)
        (check (eq? (cdr (assq 'certify-msb-interval ops)) 'tail-resumptive) => #t)
        (check (eq? (cdr (assq 'prune-moe-experts ops)) 'tail-resumptive) => #t)
        (check (eq? (cdr (assq 'check-local-exit ops)) 'tail-resumptive) => #t))
      (let ((fops (cdr (assq 'modes +full-bitplane-fw-effects-manifest+))))
        (check (eq? (cdr (assq 'probe-fast-weight fops)) 'tail-resumptive) => #t)
        (check (eq? (cdr (assq 'abort-bitplane-fw-turn fops)) 'abort-only) => #t)
        (check (eq? (cdr (assq 'speculate-fastweight-distill fops)) 'multi-shot) => #t)))

    (test-case "3. Pure 0-ULP Oracles, Local Interval Depth-Exit Tightness & Plane-2 Lock-Free MOP"
      ;; MSB interval 0-ULP exactness
      (check (certify-msb-zero-ulp-skip? 1200 400 100) => #t)
      (check (certify-msb-zero-ulp-skip? 600 400 100) => #f)
      ;; MoE top-k expert interval pruning 0-ULP exactness
      (check (certify-moe-expert-prune? 8 2 1500 500 200) => #t)
      (check (certify-moe-expert-prune? 8 8 1500 500 200) => #f)
      (check (certify-moe-expert-prune? 8 2 700 500 200) => #f)
      ;; Local interval depth-exit strictly beats global Lipschitz while enforcing recurrent safety
      (let* ((mcde (mcde-store-create 32 16 50 45 65536))
             ;; At layer 18 (14 layers remaining -> global rem = 700, 2*700 = 1400).
             ;; Margin = 400 fails global (400 <= 1400), passes tight local rem = 100 (400 > 200)!
             (d-tight (certify-local-interval-depth-exit mcde 18 900 500 100))
             ;; At layer 12 (< min-rec-layer=16 with tail rec delta > 0), MUST fail closed!
             (d-rec   (certify-local-interval-depth-exit mcde 12 5000 100 10)))
        (check (local-depth-exit-decision-exited? d-tight) => #t)
        (check (local-depth-exit-decision-exit-layer d-tight) => 18)
        (check (local-depth-exit-decision-saved-layers d-tight) => 14)
        (check (local-depth-exit-decision-exited? d-rec) => #f)
        (check (local-depth-exit-decision-recurrent-ok? d-rec) => #f))
      ;; Plane-1/2 CLOS-MOP .mix & lock-free fast paths
      (check (.@ ProgressiveColdRegime. msb-first?) => #t)
      (check (.@ SymbolicFastWeightRegime. homoiconic-rewrite?) => #t)
      (check (.@ BitPlaneFastWeightEngine. zero-ulp-exact?) => #t)
      (let ((p-sep (make-msb-plane-probe "t" 0 1 2 1400 300 100 2048 2048 "ok"))
            (p-amb (make-msb-plane-probe "t" 0 1 2 520  500 100 2048 2048 "amb")))
        (check (select-bitplane-precision-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. p-sep) => 'msb-only)
        (check (select-bitplane-precision-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. p-amb) => 'lazy-lsb-upgrade)))

    (test-case "4. Lane-B Nursery Anti-Unification -> Zero-GPU-Wave Hit on Unseen Isomorphic Prompt"
      (reset-bitplane-mop-telemetry!)
      (reset-bitplane-fw-effects-metrics!)
      (reset-bitplane-fw-actor-telemetry!)
      (let ((sup (start-bitplane-fw-kernel-supervisor!)))
        (unwind-protect
          (begin
            ;; Two concrete observations in `coding-edit` -> automatic homoiconic anti-unification!
            (let ((r1 (bitplane-fw-supervisor-distill-observation!
                        sup 'coding-edit
                        "rename foo_bar to baz_qux in src/auth.ss"
                        "(rename-symbol! 'foo_bar 'baz_qux \"src/auth.ss\")"
                        1 1 2))
                  (r2 (bitplane-fw-supervisor-distill-observation!
                        sup 'coding-edit
                        "rename alpha_one to beta_two in src/router.ss"
                        "(rename-symbol! 'alpha_one 'beta_two \"src/router.ss\")"
                        1 1 2)))
              (check (cdr r1) => 'buffered-first-observation)
              (check (car r2) => #t)
              (check (cdr r2) => 'admitted))
            ;; Unseen 3rd isomorphic prompt hits fast-weight with 0 GPU waves & 0 LSB reads!
            (let-values (((em-if em-raw get-sse) (%make-capture-sse-emitter)))
              (let* ((lsb-c (make-atomic-fxbox 0))
                     (lsb-s (make-atomic-fxbox 0))
                     (dec   (%make-mixed-progressive-decoder 0 lsb-c lsb-s))
                     (treq  (make-bitplane-fw-turn-request
                              "fw-unseen-1" "qwen4-35b" #t
                              "rename old_tok to new_tok in lib/core.ss"
                              'coding-edit 4 8 2 100 18 100
                              em-if dec #f (lambda (_tid) "")
                              (s64vector 256 1000 1000 1) #f #f))
                     (rcpt  (serve-bitplane-fw-turn-via-actor! sup treq))
                     (sse   (get-sse)))
                (check (bitplane-fw-turn-receipt-status rcpt) => 'ok-fastweight)
                (check (bitplane-fw-turn-receipt-fastweight-hit? rcpt) => #t)
                (check (bitplane-fw-turn-receipt-gpu-waves-executed rcpt) => 0)
                (check (bitplane-fw-turn-receipt-lsb-upgrades rcpt) => 0)
                (check (bitplane-fw-turn-receipt-output-text rcpt)
                       => "(rename-symbol! 'old_tok 'new_tok \"lib/core.ss\")")
                (check (sse-emitter-done-count em-raw) => 1)
                (check (%str-contains? sse "data: [DONE]") => #t)
                (check (bitplane-fw-turn-receipt-lease-conserved? rcpt) => #t)
                (check (bitplane-fw-turn-receipt-refinement-ok? rcpt) => #t)))
            ;; Curry-Howard contract gate rejects ill-typed identifier `bad(id`!
            (check (bitplane-fw-supervisor-match-fastweight
                     sup "rename bad(id to ok_id in lib/core.ss" 'coding-edit)
                   => #f))
          (stop-bitplane-fw-kernel-supervisor! sup))))

    (test-case "5. Partial Symbolic Fast-Weight -> Automatic Wave E Space-Like M-Cone Handoff"
      (let ((sup (start-bitplane-fw-kernel-supervisor!)))
        (unwind-protect
          (begin
            (let-values (((lits slots)
                          (compile-fastweight-pattern "patch {{VAR:fn:ident}} in {{VAR:p:path}}")))
              (let ((res (bitplane-fw-supervisor-distill-rule!
                           sup
                           (make-symbolic-fast-weight-rule
                             "fw-mcone-1" 'coding-edit lits slots
                             "file={{BIND:p}} fn={{BIND:fn}} arg={{HOLE:h0:identifier}} cfg={{HOLE:h1:json-value}}"
                             -1 1 2 1 2 2 (make-atomic-fxbox 0))
                           1 2 #t)))
                (check (car res) => #t)))
            (let-values (((em-if em-raw _get-sse) (%make-capture-sse-emitter)))
              (let* ((lsb-c  (make-atomic-fxbox 0))
                     (lsb-s  (make-atomic-fxbox 0))
                     (mcalls (make-atomic-fxbox 0))
                     (dec    (%make-mixed-progressive-decoder 0 lsb-c lsb-s))
                     (mact   (%make-mcone-batched-actuator (vector "ctx_id" "42") mcalls))
                     (treq   (make-bitplane-fw-turn-request
                               "fw-mcone-turn" "qwen4-35b" #t
                               "patch init_auth in server/auth.ss"
                               'coding-edit 1 8 2 100 18 100
                               em-if dec mact
                               (lambda (tid) (if (fx= tid 10) "ctx_id" "42"))
                               (s64vector 256 1000 1000 1) #f #f))
                     (rcpt   (serve-bitplane-fw-turn-via-actor! sup treq)))
                (check (bitplane-fw-turn-receipt-status rcpt) => 'ok-fastweight-mcone)
                (check (bitplane-fw-turn-receipt-fastweight-hit? rcpt) => #t)
                (check (bitplane-fw-turn-receipt-gpu-waves-executed rcpt) => 1)
                (check (atomic-fxbox-ref mcalls (memory-order acquire)) => 1)
                (check (bitplane-fw-turn-receipt-output-text rcpt)
                       => "file=server/auth.ss fn=init_auth arg=ctx_id cfg=42")
                (check (sse-emitter-done-count em-raw) => 1)
                (check (bitplane-fw-turn-receipt-refinement-ok? rcpt) => #t))))
          (stop-bitplane-fw-kernel-supervisor! sup))))

    (test-case "6. Adversarial Self-Endorsement, Root-Invalid & DRED Cone Invalidation"
      (let ((sup (start-bitplane-fw-kernel-supervisor!)))
        (unwind-protect
          (let-values (((lits slots) (compile-fastweight-pattern "go {{VAR:x:ident}}")))
            (let ((rule (make-symbolic-fast-weight-rule
                          "adv-rule" 'coding-edit lits slots "ok:{{BIND:x}}"
                          -1 1 2 1 4 0 (make-atomic-fxbox 0))))
              ;; Self-endorsement (proposer == endorser) MUST be rejected!
              (let ((r-self (bitplane-fw-supervisor-distill-rule! sup rule 2 2 #t)))
                (check (car r-self) => #f)
                (check (cdr r-self) => 'rejected-self-endorsed))
              ;; Root-invalid candidate MUST be rejected!
              (let ((r-inv (bitplane-fw-supervisor-distill-rule! sup rule 1 2 #f)))
                (check (car r-inv) => #f)
                (check (cdr r-inv) => 'rejected-root-invalid))
              ;; Distinct proposer/endorser + root-valid succeeds, then DRED cone 4 invalidates it!
              (let ((r-ok (bitplane-fw-supervisor-distill-rule! sup rule 1 2 #t)))
                (check (car r-ok) => #t)
                (check (fastweight-match-result?
                         (bitplane-fw-supervisor-match-fastweight sup "go foo_bar" 'coding-edit))
                       => #t)
                (bitplane-fw-supervisor-trigger-dred-invalidation! sup 4)
                (check (bitplane-fw-supervisor-match-fastweight sup "go foo_bar" 'coding-edit)
                       => #f))))
          (stop-bitplane-fw-kernel-supervisor! sup))))

    (test-case "7. Cold-Novelty Mixed MSB-Skip + Coalesced Parked LSB + MoE Prune + Local Exit + COW Distill"
      (let ((sup (start-bitplane-fw-kernel-supervisor!)))
        (unwind-protect
          (let-values (((em-if em-raw _get-sse) (%make-capture-sse-emitter)))
            (let-values (((lits slots) (compile-fastweight-pattern "cow {{VAR:a:ident}}")))
              (let* ((cand-rule (make-symbolic-fast-weight-rule
                                  "cow-distilled" 'coding-edit lits slots "cow={{BIND:a}}"
                                  -1 1 2 1 8 0 (make-atomic-fxbox 0)))
                     (lsb-c (make-atomic-fxbox 0))
                     (lsb-s (make-atomic-fxbox 0))
                     ;; Slots 0 & 2 (mask #b0101 = 5) MSB-separated; slots 1 & 3 ambiguous!
                     (dec   (%make-mixed-progressive-decoder 5 lsb-c lsb-s))
                     (treq  (make-bitplane-fw-turn-request
                              "cold-mixed-4" "qwen4-35b" #t "novel cold prompt" 'coding-edit
                              4 8 2 100 18 100
                              em-if dec #f (lambda (_tid) "")
                              (s64vector 256 1000 1000 1)
                              (vector cand-rule 1 2 #t) #f))
                     (rcpt  (serve-bitplane-fw-turn-via-actor! sup treq)))
                (check (bitplane-fw-turn-receipt-status rcpt) => 'ok-progressive)
                (check (bitplane-fw-turn-receipt-msb-skips rcpt) => 2)
                (check (bitplane-fw-turn-receipt-lsb-upgrades rcpt) => 2)
                (check (bitplane-fw-turn-receipt-lsb-wasted rcpt) => 0)
                ;; 2 ambiguous slots coalesced into 1 single LSB batch call!
                (check (atomic-fxbox-ref lsb-c (memory-order acquire)) => 1)
                (check (atomic-fxbox-ref lsb-s (memory-order acquire)) => 2)
                ;; 2 separated slots * 6 pruned experts = 12 pruned experts (slots 1,3 have margin 40 <= 200)
                (check (bitplane-fw-turn-receipt-moe-experts-pruned rcpt) => 12)
                (check (bitplane-fw-turn-receipt-local-exit-layer rcpt) => 18)
                (check (fx> (bitplane-fw-turn-receipt-dram-bytes-saved rcpt) 0) => #t)
                (check (bitplane-fw-turn-receipt-output-text rcpt) => "[M0][L1][M2][L3]")
                ;; COW multi-shot `clone-effect-k!` probationary distillation registered `cow-distilled`!
                (check (bitplane-fw-turn-receipt-fastweight-distilled? rcpt) => #t)
                (check (fastweight-match-result?
                         (bitplane-fw-supervisor-match-fastweight sup "cow ok_val" 'coding-edit))
                       => #t)
                (check (sse-emitter-done-count em-raw) => 1)
                (check (bitplane-fw-turn-receipt-lease-conserved? rcpt) => #t)
                (check (bitplane-fw-turn-receipt-refinement-ok? rcpt) => #t))))
          (stop-bitplane-fw-kernel-supervisor! sup))))

    (test-case "8. Adversarial Mid-Park DRED Invalidation: Zero Wasted LSB DRAM Reads & Zero Stale Resumes"
      (let ((sup (start-bitplane-fw-kernel-supervisor!)))
        (unwind-protect
          (let-values (((em-if em-raw _get-sse) (%make-capture-sse-emitter)))
            (let* ((lsb-c (make-atomic-fxbox 0))
                   (lsb-s (make-atomic-fxbox 0))
                   (dec   (%make-mixed-progressive-decoder 0 lsb-c lsb-s))
                   (treq  (make-bitplane-fw-turn-request
                            "adv-dred-lsb" "qwen4-35b" #t "ambiguous cold prompt" 'coding-edit
                            3 8 2 100 18 100
                            em-if dec #f (lambda (_tid) "")
                            (s64vector 256 1000 1000 1) #f
                            (lambda (_c)
                              (bitplane-fw-supervisor-trigger-dred-invalidation! sup 1))))
                   (rcpt  (serve-bitplane-fw-turn-via-actor! sup treq)))
              (check (bitplane-fw-turn-receipt-status rcpt) => 'aborted-dred)
              (check (atomic-fxbox-ref lsb-c (memory-order acquire)) => 0)
              (check (fx> (bitplane-fw-turn-receipt-dred-stale-rejects rcpt) 0) => #t)
              (check (bitplane-fw-turn-receipt-done-emitted? rcpt) => #f)
              (check (sse-emitter-done-count em-raw) => 0)
              (check (bitplane-fw-turn-receipt-lease-conserved? rcpt) => #t)
              (check (bitplane-fw-turn-receipt-refinement-ok? rcpt) => #t)))
          (stop-bitplane-fw-kernel-supervisor! sup))))

    (test-case "9. Live HTTP Fast-Weight Fast-Path Hook & 17-Collector Prometheus Exposition"
      (reset-default-http-bitplane-fw-supervisor!)
      (check (try-match-openai-symbolic-fastweight "http test_fn") => #f)
      (let ((sup (default-http-bitplane-fw-supervisor)))
        (unwind-protect
          (begin
            (let-values (((lits slots) (compile-fastweight-pattern "http {{VAR:sym:ident}}")))
              (bitplane-fw-supervisor-distill-rule!
                sup
                (make-symbolic-fast-weight-rule
                  "http-fw-1" 'coding-edit lits slots "ok:{{BIND:sym}}"
                  -1 1 2 1 1 0 (make-atomic-fxbox 0))
                1 2 #t))
            (let ((m (try-match-openai-symbolic-fastweight "http route_v1")))
              (check (fastweight-match-result? m) => #t)
              (check (fastweight-match-result-instantiated-text (:- m fastweight-match-result))
                     => "ok:route_v1"))
            ;; Unified 128B `still`-slab Prometheus exposition includes all 3 bitplane/fastweight collectors
            (let* ((lines (build-std-telemetry-prometheus-metrics))
                   (joined (apply string-append (map (lambda (s) (string-append s "\n")) lines))))
              (check (%str-contains? joined "bitplane_mop_") => #t)
              (check (%str-contains? joined "bitplane_fw_fx_") => #t)
              (check (%str-contains? joined "bitplane_fw_actor_") => #t)))
          (reset-default-http-bitplane-fw-supervisor!))))

    (test-case "10. Zero-GC 4000-Op Lock-Free Plane-2 Fast-Path Microbenchmark"
      (let ((p (make-msb-plane-probe "gc" 0 1 2 1800 300 100 2048 2048 "x")))
        (##gc)
        (let ((gc0 (f64vector-ref (##process-statistics) 6)))
          (let lp ((i 0) (hits 0))
            (if (fx>= i 4000)
              (let ((gc1 (f64vector-ref (##process-statistics) 6)))
                (check hits => 4000)
                (check (fl= gc1 gc0) => #t))
              (lp (fx+ i 1)
                  (if (eq? (select-bitplane-precision-fast
                             BitPlaneFastWeightEngine. ProgressiveColdRegime. p)
                           'msb-only)
                    (fx+ hits 1) hits)))))))))
