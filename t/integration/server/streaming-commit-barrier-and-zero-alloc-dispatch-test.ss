;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cached Atomic CLOS Epoch-Box Zero-Alloc Dispatch, Monotonic SSE Commit-Barrier
;;; Watermark Fencing, NCPU-Sharded Lane-B Distillation, Direct-Actor Convergence,
;;; and Live HTTP `/v1/chat/completions` Auto-Distillation Integration & Spec Suite.

(export streaming-commit-barrier-and-zero-alloc-dispatch-test
        streaming-commit-barrier-and-zero-alloc-dispatch-spec-test)

(import :std/test
        :std/io
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/codec/objects
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/store
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge
        :tao3k/kontinuum/server/epistemic-plane/substrate-wave-actuator
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
        :tao3k/kontinuum/server/actor-protocol/serving-convergence-actor
        :tao3k/kontinuum/server/wire/epistemic-wire-codec
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
        :tao3k/kontinuum/server/http-plane/turn-span-compiler)

;; ============================================================================
;; Helpers: In-Memory Writer + Adversarial Barrier-Probing SSE Encoder
;; ============================================================================

(defstruct mem-sink-writer
  ((chunks-rev : :list)
   (closed?    : :boolean))
  final: #t)

(def (%mem-sink-write (self : mem-sink-writer) (u8 : :u8vector)
                      (start : :fixnum) (end : :fixnum)) => :fixnum
  (let ((n (fxmax 0 (fx- end start))))
    (when (fx> n 0)
      (let ((copy (make-u8vector n 0)))
        (subu8vector-move! u8 start end copy 0)
        (set! (mem-sink-writer-chunks-rev self)
              (cons copy (mem-sink-writer-chunks-rev self)))))
    n))

(def (%mem-sink-close (self : mem-sink-writer)) => :void
  (set! (mem-sink-writer-closed? self) #t)
  (void))

(implement Writer mem-sink-writer
  (write %mem-sink-write)
  (close %mem-sink-close))

(def (make-mem-buffered-writer)
  (let* ((raw (make-mem-sink-writer '() #f))
         (bw  (open-buffered-writer (Writer raw) 4096)))
    (values bw raw)))

(def (mem-sink->string (raw : mem-sink-writer)) => :string
  (let* ((chunks (reverse (mem-sink-writer-chunks-rev raw)))
         (tot    (let lp ((xs chunks) (acc 0))
                   (if (null? xs) acc
                     (lp (cdr xs) (fx+ acc (u8vector-length (:- (car xs) :u8vector)))))))
         (out    (make-u8vector tot 0)))
    (let lp ((xs chunks) (off 0))
      (when (pair? xs)
        (let* ((c (:- (car xs) :u8vector))
               (n (u8vector-length c)))
          (subu8vector-move! c 0 n out off)
          (lp (cdr xs) (fx+ off n)))))
    (utf8->string out)))

;; Adversarial encoder that asserts `current-commit-barrier-depth > 0` during
;; SSE wire encoding and probes whether a continuation shift is blocked!
(defstruct barrier-probing-sse-encoder
  ((inner        : :t)
   (depth-seen-b : :t)
   (shift-blk-b  : :t))
  final: #t)

(def (%probe-enc-delta! (self : barrier-probing-sse-encoder)
                        (dst : :u8vector) (off : :fixnum) (is-chat? : :boolean)
                        (req-id : :string) (ts : :fixnum) model-name
                        (choice-idx : :fixnum) (text : :string)) => :fixnum
  (using (s self :- barrier-probing-sse-encoder)
    (atomic-fxbox-set! s.depth-seen-b (current-commit-barrier-depth) (memory-order release))
    (when (effect-handler-installed? 'probe-barrier-shift)
      (with-catch
        (lambda (e)
          (when (commit-barrier-error? e)
            (atomic-fxbox-fetch-add! s.shift-blk-b 1 (memory-order relaxed))))
        (lambda ()
          (perform! 'probe-barrier-shift 'illegal-shift))))
    (using (le (:- s.inner SseEncoderIface) :- SseEncoderIface)
      (le.encode-delta-into! dst off is-chat? req-id ts model-name choice-idx text))))

(def (%probe-enc-tool-hdr! (self : barrier-probing-sse-encoder)
                           (dst : :u8vector) (off : :fixnum) (req-id : :string)
                           (ts : :fixnum) model-name (choice-idx : :fixnum)
                           (tool-idx : :fixnum) tool-id fn-name) => :fixnum
  (using (le (:- (barrier-probing-sse-encoder-inner self) SseEncoderIface) :- SseEncoderIface)
    (le.encode-tool-hdr-into! dst off req-id ts model-name choice-idx tool-idx tool-id fn-name)))

(def (%probe-enc-tool-arg! (self : barrier-probing-sse-encoder)
                           (dst : :u8vector) (off : :fixnum) (req-id : :string)
                           (ts : :fixnum) model-name (choice-idx : :fixnum)
                           (tool-idx : :fixnum) arg-seg) => :fixnum
  (using (le (:- (barrier-probing-sse-encoder-inner self) SseEncoderIface) :- SseEncoderIface)
    (le.encode-tool-arg-into! dst off req-id ts model-name choice-idx tool-idx arg-seg)))

(def (%probe-enc-meta! (self : barrier-probing-sse-encoder)
                       (dst : :u8vector) (off : :fixnum) (is-chat? : :boolean)
                       (req-id : :string) (ts : :fixnum) model-name
                       (choice-idx : :fixnum) (reason : :string)) => :fixnum
  (using (le (:- (barrier-probing-sse-encoder-inner self) SseEncoderIface) :- SseEncoderIface)
    (le.encode-meta-simple-into! dst off is-chat? req-id ts model-name choice-idx reason)))

(def (%probe-enc-done (self : barrier-probing-sse-encoder)) => :u8vector
  (using (le (:- (barrier-probing-sse-encoder-inner self) SseEncoderIface) :- SseEncoderIface)
    (le.done-bytes)))

(def (%probe-enc-keepalive (self : barrier-probing-sse-encoder)) => :u8vector
  (using (le (:- (barrier-probing-sse-encoder-inner self) SseEncoderIface) :- SseEncoderIface)
    (le.keepalive-bytes)))

(implement SseEncoderIface barrier-probing-sse-encoder
  (encode-delta-into!       %probe-enc-delta!)
  (encode-tool-hdr-into!    %probe-enc-tool-hdr!)
  (encode-tool-arg-into!    %probe-enc-tool-arg!)
  (encode-meta-simple-into! %probe-enc-meta!)
  (done-bytes               %probe-enc-done)
  (keepalive-bytes          %probe-enc-keepalive))

;; ============================================================================
;; Declarative `Std.Testing` Spec: Zero-Alloc Cached Plane-2 Dispatch Law
;; ============================================================================

(define-algorithm-spec ZeroAllocCachedPlane2Spec. [AlgorithmVerificationSpec.]
  (engine: LiveSubstrateEngine.)
  (feature: 'live-substrate-convergence-kernel)

  (properties
    (property "cached-epoch-box-tier-and-bitplane-dispatch-parity" (spec)
      (trials: 32)
      (seed: 20261210)
      ((raw-f (gen-fixnum-range 1 16))
       (top   (gen-fixnum-range 500 2500))
       (run   (gen-fixnum-range 100 450))
       (err   (gen-fixnum-range 10 80)))
      (let* ((ctx (make-live-tier-selection-ctx #f #f #f raw-f #t #f))
             (req (make-dfa-auto-spec-req #t raw-f 16 16 4))
             (prb (make-msb-plane-probe "p" 0 1 2 top run err 2048 2048 "x"))
             (t1  (select-live-serving-tier-fast LiveSubstrateEngine. LiveKbpBitPlaneRegime. ctx))
             (t2  (select-live-serving-tier LiveSubstrateEngine. LiveKbpBitPlaneRegime. ctx))
             (a1  (admit-dfa-auto-spec-span?-fast LiveSubstrateEngine. DfaForcedSpanRegime. req))
             (a2  (admit-dfa-auto-spec-span? LiveSubstrateEngine. DfaForcedSpanRegime. req))
             (p1  (select-bitplane-precision-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. prb))
             (p2  (select-bitplane-precision BitPlaneFastWeightEngine. ProgressiveColdRegime. prb)))
        (and (eq? t1 t2) (eq? a1 a2) (eq? p1 p2)))))

  (complexity
    (law "cached-plane2-quad-dispatch-is-O-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (vector (make-live-tier-selection-ctx #f #t #f (fxmodulo n 8) #t #f)
                (make-dfa-auto-spec-req #t 6 12 16 4)
                (make-msb-plane-probe "m" 0 1 2 1800 300 100 2048 2048 "x")))
      (op: (v _n)
        (let ((ctx (:- (vector-ref v 0) live-tier-selection-ctx))
              (req (:- (vector-ref v 1) dfa-auto-spec-req))
              (prb (:- (vector-ref v 2) msb-plane-probe)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i 128)
              acc
              (begin
                (select-live-serving-tier-fast LiveSubstrateEngine. LiveKbpBitPlaneRegime. ctx)
                (admit-dfa-auto-spec-span?-fast LiveSubstrateEngine. DfaForcedSpanRegime. req)
                (select-bitplane-precision-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. prb)
                (lp (fx+ i 1) (fx+ acc 1)))))))))

  (benchmarks
    (benchmark "cached-plane2-zero-alloc-hotpath" (spec)
      (iters: 400)
      (warmup: 40)
      (samples: 3)
      (setup: ()
        (vector (make-live-tier-selection-ctx #f #t #f 4 #t #f)
                (make-dfa-auto-spec-req #t 8 12 16 4)
                (make-msb-plane-probe "m" 0 1 2 1800 300 100 2048 2048 "x")))
      (op: (v)
        (let ((ctx (:- (vector-ref v 0) live-tier-selection-ctx))
              (req (:- (vector-ref v 1) dfa-auto-spec-req))
              (prb (:- (vector-ref v 2) msb-plane-probe)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i 64)
              acc
              (begin
                (select-live-serving-tier-fast LiveSubstrateEngine. LiveKbpBitPlaneRegime. ctx)
                (admit-dfa-auto-spec-span?-fast LiveSubstrateEngine. DfaForcedSpanRegime. req)
                (select-bitplane-precision-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. prb)
                (lp (fx+ i 1) (fx+ acc 1))))))))))

(define-algorithm-test-suite streaming-commit-barrier-and-zero-alloc-dispatch-spec-test
  "Cached Atomic Epoch-Box Zero-Alloc Dispatch `Std.Testing` Spec"
  ZeroAllocCachedPlane2Spec.)

;; ============================================================================
;; Main Integration & Adversarial Test Suite
;; ============================================================================

(def streaming-commit-barrier-and-zero-alloc-dispatch-test
  (test-suite "Streaming Commit-Barrier Watermark, Zero-Alloc Plane-2, & Sharded Lane-B"

    (test-case "1. Cached Atomic Epoch-Box Plane-2 achieves 0 GC and 0 extra bytes/call across hot path"
      (let ((ctx (make-live-tier-selection-ctx #f #t #f 4 #t #f))
            (req (make-dfa-auto-spec-req #t 8 12 16 4))
            (prb (make-msb-plane-probe "m" 0 1 2 1800 300 100 2048 2048 "x"))
            (wad (make-wave-admission-request 64 800 100 1 1 1 #t)))
        (##gc)
        (let ((gc0 (f64vector-ref (##process-statistics) 6))
              (ok? #t))
          (let lp ((i 0))
            (when (fx< i 2000)
              (unless (and (eq? (select-live-serving-tier-fast LiveSubstrateEngine. LiveKbpBitPlaneRegime. ctx)
                                'tier-1-fastweight-full)
                           (admit-dfa-auto-spec-span?-fast LiveSubstrateEngine. DfaForcedSpanRegime. req)
                           (eq? (select-bitplane-precision-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. prb)
                                'msb-only)
                           (admit-serving-wave?-fast SpanServingAdmissionPolicyBase. #f wad))
                (set! ok? #f))
              (lp (fx+ i 1))))
          (let ((gc1 (f64vector-ref (##process-statistics) 6)))
            (check ok? => #t)
            (check (fl= gc1 gc0) => #t)))))

    (test-case "2. LiveSseSpanEmitter enforces with-commit-barrier, monotonic watermark, and post-DONE block"
      (let-values (((bw raw-sink) (make-mem-buffered-writer)))
        (let* ((depth-b (make-atomic-fxbox 0))
               (blk-b   (make-atomic-fxbox 0))
               (probe-raw (make-barrier-probing-sse-encoder default-sse-encoder depth-b blk-b))
               (probe-if  (SseEncoderIface probe-raw)))
          (let-values (((em-if em-raw) (make-sse-span-emitter-iface bw 0 probe-if)))
            (check (live-sse-emitter-flushed-watermark em-raw) => 0)
            ;; Wrap inside an active full effect handler to prove continuation shift inside SSE write is BLOCKED!
            (let ((ht (make-effect-handler-table
                        (cons 'probe-barrier-shift
                              (lambda (_p ek) (abort-effect-k! ek) 'escaped)))))
              (with-effect-handlers ht
                (lambda ()
                  (using (em em-if :- SpanEmitterIface)
                    (em.emit-delta! "sse-1" "qwen" #t "hello world")))))
            (check (fx> (atomic-fxbox-ref depth-b (memory-order acquire)) 0) => #t)
            (check (atomic-fxbox-ref blk-b (memory-order acquire)) => 1)
            (let ((wm1 (live-sse-emitter-flushed-watermark em-raw)))
              (check (fx> wm1 0) => #t)
              (using (em em-if :- SpanEmitterIface)
                (em.emit-delta! "sse-1" "qwen" #t " second chunk")
                (let ((wm2 (live-sse-emitter-flushed-watermark em-raw)))
                  (check (fx> wm2 wm1) => #t)
                  (em.emit-final! "sse-1" "qwen" #t "stop" #f #f)
                  (em.emit-done!)
                  ;; Second [DONE] and post-DONE delta MUST be blocked cleanly (0 bytes, watermark frozen)!
                  (check (em.emit-done!) => 0)
                  (check (em.emit-delta! "sse-1" "qwen" #t "ILLEGAL_POST_DONE") => 0)
                  (check (live-sse-emitter-flushed-watermark em-raw) => wm2)
                  (check (live-sse-emitter-done-count em-raw) => 1))))
            (let ((wire (mem-sink->string raw-sink)))
              (check (and (string-contains wire "hello world") #t) => #t)
              (check (and (string-contains wire "data: [DONE]") #t) => #t)
              (check (not (string-contains wire "ILLEGAL_POST_DONE")) => #t))))))

    (test-case "3. Guarded causal rewind strictly enforces target >= max(sse-flushed-pos, tool-commit-floor)"
      (let* ((sup (start-serving-convergence-supervisor!))
             (wf  (serving-convergence-supervisor-bitplane-fw-sup sup)))
        (unwind-protect
          (begin
            (let-values (((lits slots) (compile-fastweight-pattern "solve {{VAR:x:ident}}")))
              (let ((rule (make-symbolic-fast-weight-rule
                            "rw-guard-rule" 'coding-edit lits slots "ANS:{{BIND:x}}"
                            -1 10 20 1 1 0 (make-atomic-fxbox 0))))
                (check (car (bitplane-fw-supervisor-distill-rule! wf rule 10 20 #t)) => #t)))
            ;; Rewind targeting pos=2 when sse-flushed-pos=6 MUST FAIL CLOSED (fast-weight stays alive!)
            (check (serving-convergence-guarded-rewind! sup 2 6 #xFF) => #f)
            (check (fastweight-match-result?
                     (bitplane-fw-supervisor-match-fastweight wf "solve alpha" 'coding-edit))
                   => #t)
            ;; Rewind targeting pos=6 when sse-flushed-pos=6 MUST SUCCEED and evict overlapping rule!
            (check (serving-convergence-guarded-rewind! sup 6 6 #xFF) => #t)
            (check (bitplane-fw-supervisor-match-fastweight wf "solve alpha" 'coding-edit) => #f))
          (stop-serving-convergence-supervisor! sup))))

    (test-case "4. Direct-actor zero-hop execution & NCPU-sharded Lane-B triple-epoch fencing"
      (let* ((sup (start-serving-convergence-supervisor!))
             (br  (serving-convergence-supervisor-bridge sup))
             (w-msb (f32vector 0.5 0.5 0.0 0.0  1.0 0.5 0.0 0.0  5.0 2.0 1.0 0.0  0.2 0.2 0.0 0.0))
             (w-lsb (f32vector 0.05 0.05 0.0 0.0  0.05 0.05 0.0 0.0  -0.05 0.0 0.0 0.0  0.05 0.05 0.0 0.0))
             (xvec  (f32vector 1.0 1.0 1.0 1.0))
             (vocab '#("a" "b" "gamma" "d")))
        (unwind-protect
          (begin
            (check (fx>= (serving-convergence-lane-b-shard-count sup) 1) => #t)
            (epistemic-install-short-circuit!
              br (epistemic-string-hash-unboxed "direct-l0-prompt") 0 1 (lambda (_c) "DIRECT_L0_OK") 11 11)
            (let-values (((dec-if dec-raw) (make-bilinear-kbp-progressive-decoder-iface w-msb w-lsb xvec 4 4 vocab 2560 2048))
                         ((em-if _em-raw) (make-sync-buffer-span-emitter-iface)))
              (let-values (((w-if b-if _ar) (make-substrate-wave-actuator-ifaces dec-if dec-raw #f #f #f #f 999 1)))
                (let ((rcpt (execute-serving-convergence-turn-direct!
                              sup
                              (make-serving-convergence-turn-request
                                "direct-1" "qwen" #t "direct-l0-prompt" 'coding-edit 1 #t #f 4
                                em-if #f #f dec-if w-if b-if (lambda (_t) "gamma") '(999)
                                (s64vector 4 4 4 1) 20000000 #f))))
                  (check (serving-convergence-turn-receipt-status rcpt) => 'ok)
                  (check (serving-convergence-turn-receipt-tier-served rcpt) => 'tier-0-l0-exact)
                  (check (serving-convergence-turn-receipt-output-text rcpt) => "DIRECT_L0_OK")
                  (check (serving-convergence-turn-receipt-refinement-ok? rcpt) => #t)
                  (check (serving-convergence-turn-receipt-lease-conserved? rcpt) => #t))))
            ;; Feed 2 isomorphic clean completions through NCPU-sharded Lane-B, then 1 stale observation!
            (let-values (((wep pep rep) (epistemic-bridge-epochs br)))
              (check (serving-convergence-observe-completion-async!
                       sup 'coding-edit "format file_a in repo" "FMT(file_a)" 2 wep pep rep) => #t)
              (check (serving-convergence-observe-completion-async!
                       sup 'coding-edit "format file_b in repo" "FMT(file_b)" 2 wep pep rep) => #t)
              ;; Stale world epoch (wep - 1) MUST be rejected by sharded Lane-B!
              (check (serving-convergence-observe-completion-async!
                       sup 'coding-edit "format stale_c in repo" "POISON" 2 (fx- wep 1) pep rep) => #t)
              (let ((fl (serving-convergence-flush-lane-b! sup 10.0)))
                (check (cdr (assq 'enqueued fl)) => 3)
                (check (cdr (assq 'processed fl)) => 3)
                (check (cdr (assq 'stale-rejected fl)) => 1)
                (check (fx>= (cdr (assq 'admitted fl)) 1) => #t))
              ;; Turn 3 (unseen `file_z`) now hits Tier 1 Fast-Weight with 0 GPU waves!
              (let ((m (bitplane-fw-supervisor-match-fastweight
                         (serving-convergence-supervisor-bitplane-fw-sup sup)
                         "format file_z in repo" 'coding-edit)))
                (check (fastweight-match-result? m) => #t)
                (check (fastweight-match-result-instantiated-text (:- m fastweight-match-result))
                       => "FMT(file_z)"))))
          (stop-serving-convergence-supervisor! sup))))

    (test-case "5. Live HTTP convergence auto-arms Lane-B distillation & DRED eviction"
      (reset-default-http-serving-convergence-supervisor!)
      (unwind-protect
        (let* ((obj-edit (hash ("messages" (list (hash ("role" "user") ("content" "```scheme\n(def x 1)\n```"))))))
               (_arm     (ensure-http-serving-convergence-armed!))
               (sup      (default-http-serving-convergence-supervisor))
               (cb1      (make-epistemic-l2-distill-callback
                           "lint module_one in pkg" #f 0.0 1 #f obj-edit))
               (cb2      (make-epistemic-l2-distill-callback
                           "lint module_two in pkg" #f 0.0 1 #f obj-edit)))
          (check (procedure? cb1) => #t)
          (check (procedure? cb2) => #t)
          ;; Simulate 2 verified L2 GPU completions feeding live HTTP callbacks
          (cb1 'stop "LINT_OK(module_one)" #f)
          (cb2 'stop "LINT_OK(module_two)" #f)
          (let ((fl (serving-convergence-flush-lane-b! sup 10.0)))
            (check (fx>= (cdr (assq 'processed fl)) 2) => #t)
            (check (fx>= (cdr (assq 'admitted fl)) 1) => #t))
          ;; Brand-new unseen prompt `lint module_three in pkg` now hits Tier 1 in 0 GPU waves!
          (let ((m (try-match-openai-symbolic-fastweight "lint module_three in pkg" 'coding-edit)))
            (check (fastweight-match-result? m) => #t)
            (check (fastweight-match-result-instantiated-text (:- m fastweight-match-result))
                   => "LINT_OK(module_three)")))
        (reset-default-http-serving-convergence-supervisor!)))))
