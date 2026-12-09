;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/metal-graph-span-bridge
;;; Feature:   Real Apple Silicon Metal Graph (`open-model-session` /
;;;            `make-metal-graph-decode-backend` / `gpu-prog-sync-forced-span!`)
;;;            Bridge implementing BOTH `WaveActuatorIface` (Tier 3) AND
;;;            `BatchedWaveActuatorIface` (Tier 2 M-Cone) strictly inside
;;;            single-machine `ResidencyWaveGuard` RAII `'primary-gen` wave
;;;            borrows, `'warn` gamma/hole clamping + VSync desktop smoothness
;;;            pacing, and `'critical`/hibernated fail-closed denial.
;;;
;;; Drives real production GGUF weights (`openjev-4b` 2.3 GiB Q4_0,
;;; `Gemma-4-26B-A4B`, `Qwen4-35B-A3B` 31 GiB MoE+GDN) directly on Metal
;;; compute shaders (`csrc/backends/metal/metal_device_actuator.m`) with
;;; 100% 0-ULP exact greedy verification parity.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`,
;;; ZERO raw `mutex-lock!`, ZERO `thread-sleep!`.

(import :std/interface
        :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/metal-wave-actuator
        :tao3k/kontinuum/runtime/decode/engine
        :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
        :tao3k/kontinuum/server/epistemic-plane/mcone-hole-mop
        :tao3k/kontinuum/server/scheduler-plane/residency-wave-guard
        "metal-span-wave-actuator.ss")

(export
  (struct-out metal-graph-span-handle)
  open-metal-graph-span-handle!
  close-metal-graph-span-handle!
  metal-graph-span-begin-turn!
  metal-graph-span-wave-actuator
  metal-graph-span-batched-actuator
  metal-graph-span-prompt-tokens
  metal-graph-span-first-tok
  metal-graph-span-eos-ids
  metal-graph-span-decode-piece-fn
  run-metal-graph-sequential-baseline!)

;; ============================================================================
;; 1. Single-Authority Real Apple Silicon Metal Graph Session Handle
;; ============================================================================

(defstruct metal-graph-span-handle
  ((sess         : :t)       ;; `open-model-session` live Metal session
   (prog         : :t)       ;; `model-session-graph` GPU program
   (tenc         : :t)       ;; `make-metal-tape-encoder`
   (backend      : :t)       ;; `make-metal-graph-decode-backend`
   (eos-ids      : :list)
   (wave-bytes   : :integer)
   (fg-opt       : :t)       ;; #f (process default) or memory-floor-gov
   (track-id     : :symbol)
   (pending-tok  : :fixnum)
   (step-seed    : :fixnum)
   (prompt-toks  : :list)
   (toks-in      : :s32vector)
   (toks-out     : :s32vector)
   (utf8-buf     : :u8vector)
   (turn-mu      : :mutex)
   (closed-b     : :t))      ;; atomic-fxbox exact-once close latch
  final: #t)

(def (open-metal-graph-span-handle! (gguf-path : :string)
                                    (max-seq : :fixnum := 2048)
                                    (tok-path-opt #f)
                                    (fg-opt #f)
                                    (track-id : :symbol := 'primary-gen)
                                    (require-0ulp? : :boolean := #t))
  (let ((budget (residency-wave-guard-snapshot-budget 8 8 12000 fg-opt track-id)))
    (if (not (residency-wave-budget-admit-gpu-wave? budget))
      (begin
        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
        #f)
      (let* ((sess (if (and (string? tok-path-opt) (file-exists? tok-path-opt))
                     (open-model-session gguf-path max-seq tok-path-opt)
                     (open-model-session gguf-path max-seq))))
        (if (not sess)
          #f
          (let* ((prog (model-session-graph sess))
                 (tenc (make-metal-tape-encoder prog))
                 (eoss (model-session-eos-ids sess))
                 (bk   (make-metal-graph-decode-backend
                         prog eoss (model-session-mtp-draft-fn sess)
                         #t #f #f
                         (lambda (na lslot . rest)
                           (apply model-session-mtp-advance! sess na lslot rest))
                         require-0ulp?))
                 (wb   (with-catch (lambda (_e) 200000000)
                         (lambda () (max 1048576 (file-info-size (file-info gguf-path)))))))
            (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 0 1)
            (make-metal-graph-span-handle
              sess prog tenc bk (if (pair? eoss) eoss '(-1)) wb
              fg-opt track-id 0 1 '()
              (make-s32vector 64 0) (make-s32vector 64 -1) (make-u8vector 256 0)
              (make-mutex 'metal-graph-span-handle)
              (make-atomic-fxbox 0))))))))

(def (close-metal-graph-span-handle! h) => :void
  (when (metal-graph-span-handle? h)
    (using (mh h :- metal-graph-span-handle)
      (when (fx= (atomic-fxbox-swap! mh.closed-b 1 (memory-order acquire-release)) 0)
        (with-catch void (lambda () (model-session-close! mh.sess)))
        (set! mh.sess #f)
        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 8 1))))
  (void))

;; Prefill one user turn onto the live Metal graph session strictly inside
;; `ResidencyWaveGuard`. Returns `#t` on success or `#f` fail-closed if
;; residency pressure is `'critical` / track is hibernated.
(def (metal-graph-span-begin-turn! (h : metal-graph-span-handle)
                                   (user-text : :string)
                                   (enable-thinking? : :boolean := #f)) => :boolean
  (using (mh h :- metal-graph-span-handle)
    (if (or (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
            (not mh.sess))
      #f
      (with-owned-mutex-wait mh.turn-mu
        (let ((budget (residency-wave-guard-snapshot-budget 8 8 12000 mh.fg-opt mh.track-id)))
          (if (not (residency-wave-budget-admit-gpu-wave? budget))
            (begin
              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
              #f)
            (let* ((wire (string-append "\x01;user\x02;" user-text))
                   (ntok (residency-wave-guard-execute!
                           (lambda ()
                             (model-session-reset! mh.sess)
                             (model-session-begin-chat-ex! mh.sess wire enable-thinking?))
                           (lambda (_deny)
                             (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                             -99)
                           mh.fg-opt mh.track-id)))
              (if (fx<= (:- ntok :fixnum) 0)
                #f
                (let ((pids (model-session-last-prompt-ids mh.sess))
                      (ftok (:- (model-session-next-input-tok mh.sess) :fixnum)))
                  (set! mh.prompt-toks (if (list? pids) pids '()))
                  (set! mh.pending-tok ftok)
                  (set! mh.step-seed 1)
                  (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 9 (:- ntok :fixnum))
                  #t)))))))))

(def (metal-graph-span-prompt-tokens (h : metal-graph-span-handle)) => :list
  (metal-graph-span-handle-prompt-toks h))

(def (metal-graph-span-first-tok (h : metal-graph-span-handle)) => :fixnum
  (metal-graph-span-handle-pending-tok h))

(def (metal-graph-span-eos-ids (h : metal-graph-span-handle)) => :list
  (metal-graph-span-handle-eos-ids h))

(def (metal-graph-span-decode-piece-fn (h : metal-graph-span-handle)) => :procedure
  (using (mh h :- metal-graph-span-handle)
    (lambda (tid)
      (if (or (not (fixnum? tid)) (fx< tid 0) (not mh.sess))
        ""
        (let ((plen (:- (model-session-decode-token->utf8! mh.sess tid #f mh.utf8-buf) :fixnum)))
          (if (fx> plen 0)
            (bytes->string (subu8vector mh.utf8-buf 0 plen))
            ""))))))

;; ============================================================================
;; 2. Real Apple Silicon Metal `WaveActuatorIface` & `BatchedWaveActuatorIface`
;; ============================================================================

(def (%mg-exec-coalesced-wave! (self : metal-graph-span-handle)
                               sync-s32 sync-n draft-s32 draft-n _mcde-ok?)
  (using (mh self :- metal-graph-span-handle)
    (if (or (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
            (not mh.sess))
      (vector 0 -1 0 #f 0)
      (with-owned-mutex-wait mh.turn-mu
        (let* ((sn     (fxmax 0 (:- sync-n :fixnum)))
               (dn     (fxmax 0 (:- draft-n :fixnum)))
               (budget (residency-wave-guard-snapshot-budget 8 (fxmax 1 dn) 12000 mh.fg-opt mh.track-id)))
          (if (not (residency-wave-budget-admit-gpu-wave? budget))
            (begin
              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
              (vector 0 -1 0 #f 0))
            ;; Step 1: Optional R1 DFA-forced span lazy KV/GDN sync (0 LM-Head DRAM!)
            (let ((sync-ok?
                   (if (fx<= sn 0)
                     #t
                     (let ((rc (residency-wave-guard-execute!
                                 (lambda ()
                                   (s32vector-set! mh.toks-in 0 mh.pending-tok)
                                   (let cp ((i 0 :- :fixnum))
                                     (when (fx< i (fx- sn 1))
                                       (s32vector-set! mh.toks-in (fx+ i 1)
                                                       (s32vector-ref (:- sync-s32 :s32vector) i))
                                       (cp (fx+ i 1))))
                                   (gpu-prog-sync-forced-span! mh.prog mh.tenc mh.toks-in sn 0))
                                 (lambda (_deny)
                                   (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                   -99)
                                 mh.fg-opt mh.track-id)))
                       (if (fx>= (:- rc :fixnum) 0)
                         (begin
                           (set! mh.pending-tok (s32vector-ref (:- sync-s32 :s32vector) (fx- sn 1)))
                           (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 5 sn)
                           #t)
                         #f)))))
              (if (not sync-ok?)
                (begin
                  (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
                  (vector 0 -1 0 #f 0))
                ;; Step 2: Single Coalesced Metal Wave (`1 + eff-dn` tokens -> 0-ULP Exact Parity!)
                (let* ((bk      (:- mh.backend decode-backend))
                       (cur-p   (:- ((decode-backend-pos-fn bk)) :fixnum))
                       (max-s   (:- ((decode-backend-max-seq-fn bk)) :fixnum))
                       (seq-rem (fxmax 0 (fx- max-s 1 cur-p)))
                       (raw-dn  (fxmin dn (fxmin (residency-wave-budget-max-gamma budget)
                                                 (fxmin 15 seq-rem))))
                       ;; Apple Silicon Metal 8-row SIMD/GDN tile alignment: avoid the B=9..11
                       ;; anti-tile cliff (2-tile latency for ~1 tile of tokens) by snapping
                       ;; [8..10] down to 7 (exact 1-tile B=8) while allowing [11..15] (2-tile B=12..16).
                       (eff-dn  (if (and (fx>= raw-dn 8) (fx<= raw-dn 10)) 7 raw-dn))
                       (seed    mh.step-seed))
                  (set! mh.step-seed (fx+ seed 1))
                  (cond
                   ((fx<= seq-rem 0)
                    (vector 0 (car mh.eos-ids) 0 #f 0))
                   ((fx= eff-dn 0)
                    ;; Pure 1-token real Metal wave (`step-fn`)
                    (let ((res (residency-wave-guard-execute!
                                 (lambda ()
                                   (let-values (((nt nanf) ((decode-backend-step-fn bk) mh.pending-tok 0.0 seed)))
                                     (cons nt nanf)))
                                 (lambda (_deny)
                                   (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                   (cons -1 1))
                                 mh.fg-opt mh.track-id)))
                      (let ((nt   (:- (car res) :fixnum))
                            (nanf (:- (cdr res) :fixnum)))
                        (if (or (fx< nt 0) (not (fx= nanf 0)))
                          (begin
                            (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
                            (vector 0 -1 0 #f 0))
                          (begin
                            (set! mh.pending-tok nt)
                            (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 1 1)
                            (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 2 1)
                            (vector 0 nt 220 #f mh.wave-bytes))))))
                   (else
                    ;; Coalesced `(1 + eff-dn)`-token real Metal speculative verification wave!
                    (let ((batch-n (fx+ 1 eff-dn)))
                      (s32vector-set! mh.toks-in 0 mh.pending-tok)
                      (let cp ((i 0 :- :fixnum))
                        (when (fx< i eff-dn)
                          (s32vector-set! mh.toks-in (fx+ i 1)
                                          (s32vector-ref (:- draft-s32 :s32vector) i))
                          (cp (fx+ i 1))))
                      (let ((res (residency-wave-guard-execute!
                                   (lambda ()
                                     (let-values (((na nanf)
                                                   ((decode-backend-verify-batch-fn bk)
                                                    mh.toks-in batch-n 0.0 seed mh.toks-out)))
                                       (cons na nanf)))
                                   (lambda (_deny)
                                     (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                     (cons 0 1))
                                   mh.fg-opt mh.track-id)))
                        (let ((na   (:- (car res) :fixnum))
                              (nanf (:- (cdr res) :fixnum)))
                          (if (or (fx<= na 0) (not (fx= nanf 0)))
                            (begin
                              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 10 1)
                              (vector 0 -1 0 #f 0))
                            (let* ((acc-draft (fxmax 0 (fxmin eff-dn (fx- na 1))))
                                   (bonus-tok (s32vector-ref mh.toks-out acc-draft)))
                              (set! mh.pending-tok bonus-tok)
                              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 1 1)
                              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 2 na)
                              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 3 eff-dn)
                              (when (fx> acc-draft 0)
                                (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 4 acc-draft))
                              (vector acc-draft bonus-tok (if (fx> acc-draft 0) 60 220) #f mh.wave-bytes)))))))))))))))))

;; Single-model 5 GiB floor compliant Tier 2 M-Cone hole-fill wave actuator over
;; the active Metal graph session (never allocates a second Metal model!).
(def (%mg-exec-batched-mcone-wave! (self : metal-graph-span-handle)
                                   _hole-ids _sync-vecs _sync-lens
                                   draft-vecs draft-lens _cone-masks batch-n _mcde-flags)
  (using (mh self :- metal-graph-span-handle)
    (let ((bn (fxmax 0 (:- batch-n :fixnum))))
      (if (or (fx<= bn 0)
              (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
              (not mh.sess))
        (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0)
        (let* ((budget (residency-wave-guard-snapshot-budget bn 8 12000 mh.fg-opt mh.track-id))
               (cap-h  (fxmin bn (residency-wave-budget-max-holes budget))))
          (if (or (not (residency-wave-budget-admit-gpu-wave? budget)) (fx<= cap-h 0))
            (begin
              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
              (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0))
            (let ((out-vec (make-vector bn (vector 0 -1 0 #f 1000 200 100))))
              ;; Advance active holes cleanly through the single resident Metal graph session
              (let lp ((i 0 :- :fixnum))
                (when (fx< i cap-h)
                  (let* ((dl (s32vector-ref (:- draft-lens :s32vector) i))
                         (dv (vector-ref (:- draft-vecs :vector) i))
                         (wv (%mg-exec-coalesced-wave! self '#s32() 0 (if (s32vector? dv) dv '#s32()) dl #f)))
                    (vector-set! out-vec i
                      (vector (vector-ref wv 0) (vector-ref wv 1) (vector-ref wv 2) (vector-ref wv 3)
                              1000 200 100)))
                  (lp (fx+ i 1))))
              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 6 cap-h)
              (vector out-vec mh.wave-bytes))))))))

(implement WaveActuatorIface metal-graph-span-handle
  (exec-coalesced-wave! %mg-exec-coalesced-wave!))

(implement BatchedWaveActuatorIface metal-graph-span-handle
  (exec-batched-mcone-wave! %mg-exec-batched-mcone-wave!))

(def (metal-graph-span-wave-actuator (h : metal-graph-span-handle))
  (WaveActuatorIface h))

(def (metal-graph-span-batched-actuator (h : metal-graph-span-handle))
  (BatchedWaveActuatorIface h))

;; ============================================================================
;; 3. Reference 1-Token Sequential Greedy Baseline on Real Metal Graph
;; ============================================================================

;; Executes strict 1-token-at-a-time greedy Metal decoding on `h` for `user-text`
;; and returns `(values output-text token-ids-list decode-waves decode-ms total-ms)`.
(def (run-metal-graph-sequential-baseline! (h : metal-graph-span-handle)
                                           (user-text : :string)
                                           (max-tokens : :fixnum)
                                           (enable-thinking? : :boolean := #f))
  (let ((t0 (time->seconds (current-time))))
    (unless (metal-graph-span-begin-turn! h user-text enable-thinking?)
      (error "run-metal-graph-sequential-baseline!: begin-turn failed"))
    (using (mh h :- metal-graph-span-handle)
      (let* ((bk      (:- mh.backend decode-backend))
             (step-fn (decode-backend-step-fn bk))
             (dec-fn  (metal-graph-span-decode-piece-fn h))
             (eoss    mh.eos-ids)
             (t-dec0  (time->seconds (current-time))))
        (let lp ((step 0 :- :fixnum)
                 (in-tok mh.pending-tok :- :fixnum)
                 (ids-rev '())
                 (parts-rev '()))
          (if (fx>= step max-tokens)
            (values (apply string-append (reverse parts-rev))
                    (reverse ids-rev)
                    step
                    (* (- (time->seconds (current-time)) t-dec0) 1000.0)
                    (* (- (time->seconds (current-time)) t0) 1000.0))
            (let-values (((nt nanf) (step-fn in-tok 0.0 (fx+ 1 step))))
              (if (or (fx< nt 0) (not (fx= nanf 0)) (and (memv nt eoss) #t))
                (values (apply string-append (reverse parts-rev))
                        (reverse ids-rev)
                        (fx+ step 1)
                        (* (- (time->seconds (current-time)) t-dec0) 1000.0)
                        (* (- (time->seconds (current-time)) t0) 1000.0))
                (lp (fx+ step 1) nt (cons nt ids-rev) (cons (dec-fn nt) parts-rev))))))))))
