;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Full-KV Exact Chunked Prefill & Zero-Re-Prefill Live M-Cone Handoff Coordinator
;;; (`runtime/residency/epistemic-full-kv-prefill.ss`).
;;;
;;; Formally verified in:
;;;   `dev/proofs/lean/InferenceContextSystem/FullKvPrefillAndLiveMconeHandoffSafety.lean`
;;;   (`LeanPoo.C4.VerifiedOrder` + 12 theorems + `[RED-NEG-FK-1..6]`).
;;;
;;; Architectural Properties:
;;;   1. Declarative SSOT prefill mode selection: whenever `C4RewriterStack.` has
;;;      ANY active full-KV attention accelerator (`certified-super32`,
;;;      `mimo-sparse-topm`, `mimo-flash`, `super-topm`, or `super32`), single-stream
;;;      chat prefill routes through exact `<= 512`-token chunked linear prefill
;;;      (`oopp-compacted? == #f`, UMA `< 5.0 GiB` safe at 32K) instead of lossy
;;;      OOPP KV compaction.
;;;   2. Fail-closed compacted-state rejection: if a prior turn compacted KV and
;;;      a full-KV accelerator is subsequently attached, resumes fail closed to
;;;      clean cold linear prefill (`start-pos = 0, oopp-compacted? = #f`).
;;;   3. Zero-Re-Prefill Live Single-Stream -> M-Cone (`is_tree = 2`) Handoff:
;;;      resolves exact `P`-token spine reuse via direct live hit (`gpu-prog-pos == P`)
;;;      or intact uncompacted `CrossTurnCartridgeManager.` checkpoint restore
;;;      (`0 ms` re-prefill instead of full 32K spine recomputation).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO raw mutexes, ZERO host paths.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/residency/cross-turn-cartridge)

(export
  +exact-linear-prefill-max-chunk+
  epistemic-prefill-select-mode
  epistemic-prefill-resolve-start!
  epistemic-prefill-exact-linear-delta!
  epistemic-resolve-mcone-prefix!
  EpistemicFullKvPrefillCoordinator.)

;; UMA-safe upper bound (`<= 512` tokens/wave) proven in
;; `FullKvPrefillAndLiveMconeHandoffSafety.lean` (`fk_exact_chunk_bounded`)
;; so 32K linear full-KV prefill stays cleanly below the `5.0 GiB` GPU residency line.
(def +exact-linear-prefill-max-chunk+ 512)

;; Declaratively choose `'exact-linear-chunked` whenever `c4-stack` has an active
;; full-KV attention accelerator, else `'oopp-async-compacted`.
(def (epistemic-prefill-select-mode (stack : c4-rewriter-stack)) => :symbol
  (if (c4-rewriter-stack-requires-full-kv? stack)
    'exact-linear-chunked
    'oopp-async-compacted))

;; Resolve effective prefill start offset from `plan`, failing closed to `0`
;; (`(reset-fn)`) whenever `c4-stack` requires uncompacted full KV but the
;; live state or restored cartridge checkpoint has `oopp-compacted? == #t`
;; (`[RED-NEG-FK-2]`).
(def (epistemic-prefill-resolve-start!
       prog
       (stack : c4-rewriter-stack)
       (cartridge : cross-turn-cartridge-manager)
       (plan : cross-turn-prefill-plan)
       reset-fn) => :fixnum
  (let* ((req-full? (c4-rewriter-stack-requires-full-kv? stack))
         (act       (cross-turn-prefill-plan-action plan))
         (st-pos    (cross-turn-prefill-plan-start-pos plan)))
    (cond
      ((eq? act 'live-continue)
       (if (and req-full? prog (gpu-program-oopp-compacted? prog))
         (begin (reset-fn) 0)
         st-pos))
      ((eq? act 'cartridge-restore)
       (let ((ckpt (cross-turn-prefill-plan-checkpoint plan)))
         (if (or (not (cartridge-checkpoint? ckpt))
                 (and req-full? (cartridge-checkpoint-oopp-compacted? (:- ckpt cartridge-checkpoint))))
           (begin (reset-fn) 0)
           (if (cross-turn-restore-checkpoint! cartridge (:- ckpt cartridge-checkpoint))
             (if (and req-full? prog (gpu-program-oopp-compacted? prog))
               (begin (reset-fn) 0)
               st-pos)
             (begin (reset-fn) 0)))))
      (else
       (reset-fn)
       0))))

;; Execute exact chunked linear full-KV delta prefill for `s32[start-off .. start-off + del-n)`
;; in chunks of `<= max-chunk` (`512`) tokens without invoking OOPP compaction
;; (`oopp-compacted?` remains `#f`).
;; Uses `N = 2` double-buffered async ticket pipelining (`gpu-prog-set-stage-slot! 0 <-> 1`,
;; `DyadicWideWaveAndSlcLifecycleSafety.lean` Theorems DW-3a..3c & `[RED-NEG-DW-3..4]`)
;; whenever `(not (procedure? on-chunk))` and `(not (gpu-prog-has-ple? prog))` and
;; `del-n > max-chunk`, overlapping CPU staging of chunk `k + 1` with GPU execution of
;; chunk `k` while unconditionally draining tickets and restoring `stage-slot := 0`.
(def (epistemic-prefill-exact-linear-delta!
       prog
       (tenc : graph-tape-encoder)
       (s32 : :s32vector)
       (start-off : :fixnum)
       (del-n : :fixnum)
       max-chunk: (max-chunk : :fixnum := +exact-linear-prefill-max-chunk+)
       on-chunk:  (on-chunk #f)) => :fixnum
  (if (fx<= del-n 0)
    0
    (let* ((cap-c  (fxmax 1 (fxmin +exact-linear-prefill-max-chunk+ max-chunk)))
           (lim-c  (fxmin cap-c del-n))
           (nops   (gpu-prog-op-count prog))
           (async? (and (not (procedure? on-chunk))
                        (or (not (gpu-prog-has-ple? prog))
                            (pair? (gpu-prog-ple-slot-pair prog)))
                        (fx> del-n cap-c)))
           (cbuf0  (make-s32vector lim-c 0))
           (cbuf1  (if async? (make-s32vector lim-c 0) cbuf0))
           (meta4  (make-u32vector 4 0)))
      (gpu-prog-ensure-batch-capacity! prog lim-c)
      (if (not async?)
        (let lp ((off 0) (first? #t))
          (when (fx< off del-n)
            (let* ((c   (fxmin cap-c (fx- del-n off)))
                   (pos (fx+ start-off off))
                   (vec (if (fx= c lim-c) cbuf0 (make-s32vector c 0))))
              (do ((i 0 (fx+ i 1))) ((fx>= i c))
                (s32vector-set! vec i (s32vector-ref s32 (fx+ pos i))))
              (let ((rc0 (gpu-prog-begin-wave! prog vec c 0 #f)))
                (unless (fx= rc0 0)
                  (error "epistemic-prefill-exact-linear-delta!: begin-wave failed" rc0 pos c))
                (let ((tk (graph-tape-submit-range! tenc 0 nops c pos 0 0)))
                  (when (fx< tk 0)
                    (error "epistemic-prefill-exact-linear-delta!: submit failed" tk pos c))
                  (let ((rcw (gpu-prog-wait-ticket! prog tk)))
                    (gpu-prog-release-tickets! prog)
                    (unless (fx= rcw 0)
                      (error "epistemic-prefill-exact-linear-delta!: wait failed" rcw pos c)))
                  (let ((rce (gpu-prog-end-wave! prog c 0 1 #f meta4)))
                    (unless (fx= rce 0)
                      (error "epistemic-prefill-exact-linear-delta!: end-wave failed" rce pos c)))))
              (when (procedure? on-chunk)
                (on-chunk pos c first?))
              (lp (fx+ off c) #f))))
        (let ((in-flight -1))
          (unwind-protect
            (let lp ((off 0) (slot 0))
              (when (fx< off del-n)
                (let* ((c    (fxmin cap-c (fx- del-n off)))
                       (pos  (fx+ start-off off))
                       (base (if (fx= slot 0) cbuf0 cbuf1))
                       (vec  (if (fx= c lim-c) base (make-s32vector c 0))))
                  (do ((i 0 (fx+ i 1))) ((fx>= i c))
                    (s32vector-set! vec i (s32vector-ref s32 (fx+ pos i))))
                  (gpu-prog-set-stage-slot! prog slot)
                  (let ((rc0 (gpu-prog-begin-wave! prog vec c 0 #f)))
                    (unless (fx= rc0 0)
                      (error "epistemic-prefill-exact-linear-delta!: async begin-wave failed" rc0 pos c))
                    (let ((tk (graph-tape-submit-range! tenc 0 nops c pos 0 0)))
                      (when (fx< tk 0)
                        (error "epistemic-prefill-exact-linear-delta!: async submit failed" tk pos c))
                      (let ((prev-tk in-flight))
                        (set! in-flight tk)
                        (when (fx>= prev-tk 0)
                          (let ((rcw (gpu-prog-wait-ticket! prog prev-tk)))
                            (unless (fx= rcw 0)
                              (error "epistemic-prefill-exact-linear-delta!: async wait failed" rcw pos c))))
                        (let ((rce (gpu-prog-end-wave! prog c 0 1 #f meta4)))
                          (unless (fx= rce 0)
                            (error "epistemic-prefill-exact-linear-delta!: async end-wave failed" rce pos c))))))
                  (lp (fx+ off c) (fx- 1 slot)))))
            (let ((rem-tk in-flight))
              (set! in-flight -1)
              (when (fx>= rem-tk 0)
                (gpu-prog-wait-ticket! prog rem-tk))
              (gpu-prog-release-tickets! prog)
              (gpu-prog-set-stage-slot! prog 0)))))
      del-n)))

(def (%prefix->s32 prefix-toks) => :s32vector
  (cond
    ((s32vector? prefix-toks) (:- prefix-toks :s32vector))
    ((list? prefix-toks)
     (let* ((n (length prefix-toks)) (v (make-s32vector n 0)))
       (let lp ((xs prefix-toks) (i 0)) => :s32vector
         (if (null? xs) v
           (begin (s32vector-set! v i (:- (car xs) :fixnum)) (lp (cdr xs) (fx+ i 1)))))))
    ((vector? prefix-toks)
     (let* ((n (vector-length prefix-toks)) (v (make-s32vector n 0)))
       (do ((i 0 (fx+ i 1))) ((fx>= i n))
         (s32vector-set! v i (:- (vector-ref prefix-toks i) :fixnum)))
       v))
    (else '#s32())))

;; Resolve whether an incoming M-Cone (`is_tree = 2`) shared spine `prefix-toks`
;; can execute with ZERO spine re-prefill (`FullKvPrefillAndLiveMconeHandoffSafety.lean`
;; Theorems `fk_live_handoff_sound`, `fk_live_direct_zero_reprefill`,
;; `fk_cartridge_restore_zero_reprefill`, and `[RED-NEG-FK-4..5]`):
;;   - Case A (`'live-direct`): `gpu-prog-pos == P`, uncompacted, exact `live-toks` LCP == `P`.
;;   - Case B (`'cartridge-restore`): intact uncompacted checkpoint at exact `pos == P`,
;;     restored in `O(1)` via `cross-turn-restore-checkpoint!`.
;;   - Case C (`'cold-spine-prefill`): returns `#f` so `mimo-wave-coalescer` runs
;;     chunked `<= 512` exact spine prefill.
;; Returns `(values reuse-live-pos-or-#f handoff-kind)`.
(def (epistemic-resolve-mcone-prefix!
       prog
       (cartridge : cross-turn-cartridge-manager)
       prefix-toks)
  (let* ((pvec (:- (%prefix->s32 prefix-toks) :s32vector))
         (P    (s32vector-length pvec)))
    (if (or (fx<= P 0) (not prog))
      (values #f 'cold-spine-prefill)
      (using (m cartridge :- cross-turn-cartridge-manager)
        (let* ((comp? (and (gpu-program-oopp-compacted? prog) #t))
               (gpos  (:- (gpu-prog-pos prog) :fixnum)))
          (if (and (not comp?)
                   (fx= gpos P)
                   (fx>= m.live-len P)
                   (fx= (s32-lcp-len m.live-toks m.live-len pvec P) P))
            (values P 'live-direct)
            (let* ((plan (cross-turn-plan-prefill cartridge pvec P))
                   (act  (cross-turn-prefill-plan-action plan))
                   (spos (cross-turn-prefill-plan-start-pos plan))
                   (ckpt (cross-turn-prefill-plan-checkpoint plan)))
              (if (and (eq? act 'cartridge-restore)
                       (fx= spos P)
                       (cartridge-checkpoint? ckpt)
                       (not (cartridge-checkpoint-oopp-compacted? (:- ckpt cartridge-checkpoint)))
                       (cross-turn-restore-checkpoint! cartridge (:- ckpt cartridge-checkpoint))
                       (not (gpu-program-oopp-compacted? prog))
                       (fx= (gpu-prog-pos prog) P))
                (values P 'cartridge-restore)
                (values #f 'cold-spine-prefill)))))))))

(.def (EpistemicFullKvPrefillCoordinator. self [AlgorithmEngineBase.])
  feature-name:        'residency-epistemic-full-kv-prefill-and-live-mcone-handoff
  implementation-name: 'exact-chunked-full-kv-prefill-and-zero-reprefill-mcone-coordinator
  zero-ulp-exact?:     #t
  max-chunk-tokens:    +exact-linear-prefill-max-chunk+
  select-mode:         epistemic-prefill-select-mode
  resolve-start!:      epistemic-prefill-resolve-start!
  prefill-delta!:      epistemic-prefill-exact-linear-delta!
  resolve-mcone-live!: epistemic-resolve-mcone-prefix!)
