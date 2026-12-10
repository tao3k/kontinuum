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
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/runtime/decode/metal-wave-actuator
        :tao3k/kontinuum/runtime/decode/engine
        :tao3k/kontinuum/runtime/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
        :tao3k/kontinuum/server/epistemic-plane/mcone-hole-mop
        :tao3k/kontinuum/server/scheduler-plane/residency-wave-guard
        "metal-span-wave-actuator.ss")

(export
  (struct-out metal-graph-span-handle)
  open-metal-graph-span-handle!
  close-metal-graph-span-handle!
  metal-graph-span-begin-turn!
  metal-graph-span-begin-turn-wire!
  metal-graph-span-begin-turn-messages!
  metal-graph-span-continue-user-turn!
  metal-graph-span-last-begin-stats
  metal-graph-span-evict-prefix-cache!
  metal-graph-span-prefix-cache-stats
  metal-graph-span-wave-actuator
  metal-graph-span-batched-actuator
  metal-graph-span-prompt-tokens
  metal-graph-span-first-tok
  metal-graph-span-eos-ids
  metal-graph-span-decode-piece-fn
  run-metal-graph-sequential-baseline!
  run-metal-graph-sequential-baseline-wire!
  run-metal-graph-sequential-baseline-encoded!)

;; ============================================================================
;; 1. Single-Authority Real Apple Silicon Metal Graph Session Handle
;; ============================================================================

(def %mg-hook-seq-b (make-atomic-fxbox 0))

(defstruct metal-graph-span-handle
  (sess                        ;; `open-model-session` live Metal session
   prog                        ;; `model-session-graph` GPU program
   tenc                        ;; `make-metal-tape-encoder`
   backend                     ;; `make-metal-graph-decode-backend`
   (eos-ids      : :list)
   (wave-bytes   : :integer)
   fg-opt                      ;; #f (process default) or memory-floor-gov
   (track-id     : :symbol)
   (pending-tok  : :fixnum)
   (step-seed    : :fixnum)
   (prompt-toks  : :list)
   (toks-in      : :s32vector)
   (toks-out     : :s32vector)
   (utf8-buf     : :u8vector)
   (turn-mu      : :mutex)
   closed-b                    ;; atomic-fxbox exact-once close latch
   ;; Dual-anchor zero-reset GPU KV+GDN state (exact prompt-end + pre-think multi-turn ping-pong!)
   (prefix-slot-id       : :fixnum)
   (prefix-slot-epoch    : :fixnum)
   (prefix-pf-toks       : :list)
   (prefix-full-toks     : :list)
   (prefix-wire          : :string)
   (prefix-think?        : :boolean)
   (mt-slot-id           : :fixnum)
   (mt-slot-epoch        : :fixnum)
   (mt-pf-toks           : :list)
   (eph-tail-nt          : :fixnum)
   (eph-tail-th          : :fixnum)
   (close-toks-nt        : :list)
   (close-toks-th        : :list)
   (bos-len              : :fixnum)
   (live-kv-rev          : :list)     ;; exact tokens committed in GPU KV+GDN `[0..gpu-prog-pos-1]` reversed
   (live-kv-len          : :fixnum)   ;; MUST match `(gpu-prog-pos prog)` for live LCP reuse
   (last-begin-ntok      : :fixnum)
   (last-begin-saved     : :fixnum)
   (last-begin-delta     : :fixnum)
   (last-begin-ms        : :flonum)
   (prefix-hits          : :fixnum)
   (prefix-tokens-saved  : :fixnum)
   (prefix-evictions     : :fixnum)
   (prefix-evict-ack     : :fixnum)
   prefix-evict-req-b                 ;; SRFI-230 atomic-fxbox for deadlock-free deferred trip eviction
   (evict-hook-id        : :symbol)
   evict-cb-opt)
  final: #t)

(def (%mg-list-take xs (k : :fixnum)) => :list
  (let lp ((cur xs) (n k) (acc '()))
    => :list
    (if (or (fx<= n 0) (null? cur))
      (reverse acc)
      (lp (cdr cur) (fx- n 1) (cons (car cur) acc)))))

(def (%mg-list-prefix? pref xs) => :boolean
  (let lp ((a pref) (b xs))
    => :boolean
    (cond ((null? a) #t)
          ((null? b) #f)
          ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (lp (cdr a) (cdr b)))
          (else #f))))

(def (%mg-lcp-len (a : :list) (b : :list) (limit : :fixnum)) => :fixnum
  (let lp ((xs a) (ys b) (k 0 :- :fixnum))
    => :fixnum
    (if (or (fx>= k limit) (null? xs) (null? ys))
      k
      (if (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum))
        (lp (cdr xs) (cdr ys) (fx+ k 1))
        k))))

(def (%mg-list-take-rev (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (n k) (acc '() :- :list))
    => :list
    (if (or (fx<= n 0) (null? cur))
      acc
      (lp (cdr cur) (fx- n 1) (cons (car cur) acc)))))

(def (%mg-release-prefix-slot-locked! (mh : metal-graph-span-handle) (count-evict? : :boolean)) => :boolean
  (let* ((sid  (metal-graph-span-handle-prefix-slot-id mh))
         (msid (metal-graph-span-handle-mt-slot-id mh))
         (had? (or (fx>= sid 0) (fx>= msid 0) (fx> (metal-graph-span-handle-live-kv-len mh) 0))))
    (when (metal-graph-span-handle-sess mh)
      (let ((pool (model-session-gdn-pool (metal-graph-span-handle-sess mh))))
        (when (fx>= sid 0)
          (with-catch void (lambda () (gdn-pool-release-slot! pool sid))))
        (when (fx>= msid 0)
          (with-catch void (lambda () (gdn-pool-release-slot! pool msid))))))
    (set! (metal-graph-span-handle-prefix-slot-id mh) -1)
    (set! (metal-graph-span-handle-prefix-pf-toks mh) '())
    (set! (metal-graph-span-handle-prefix-full-toks mh) '())
    (set! (metal-graph-span-handle-prefix-wire mh) "")
    (set! (metal-graph-span-handle-prefix-think? mh) #f)
    (set! (metal-graph-span-handle-mt-slot-id mh) -1)
    (set! (metal-graph-span-handle-mt-pf-toks mh) '())
    (when count-evict?
      (set! (metal-graph-span-handle-live-kv-rev mh) '())
      (set! (metal-graph-span-handle-live-kv-len mh) 0)
      (when (metal-graph-span-handle-sess mh)
        (with-catch void (lambda () (model-session-reset! (metal-graph-span-handle-sess mh))))))
    (when (and had? count-evict?)
      (set! (metal-graph-span-handle-prefix-evictions mh)
            (fx+ (metal-graph-span-handle-prefix-evictions mh) 1))
      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 13 1))
    had?))

(def (%mg-drain-pending-evict-locked! (mh : metal-graph-span-handle)) => :void
  (let ((req (:- (atomic-fxbox-ref (metal-graph-span-handle-prefix-evict-req-b mh) (memory-order acquire)) :fixnum)))
    (when (not (fx= req (metal-graph-span-handle-prefix-evict-ack mh)))
      (set! (metal-graph-span-handle-prefix-evict-ack mh) req)
      (%mg-release-prefix-slot-locked! mh #t)))
  (void))

;; Deadlock-free physical prefix-cache eviction:
;;   - When called from an external thread (e.g., OS telemetry/swap-cliff trip),
;;     acquires `mh.turn-mu` and frees the GPU GDN/KV prefix slot immediately.
;;   - When triggered synchronously on the SAME thread already holding `mh.turn-mu`
;;     (mid-wave fault trip), bumps the atomic latch so the wave drains & frees
;;     the slot before releasing `mh.turn-mu` (ZERO self-deadlock!).
(def (metal-graph-span-evict-prefix-cache! (h : metal-graph-span-handle)) => :boolean
  (using (mh h :- metal-graph-span-handle)
    (if (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
      #f
      (begin
        (atomic-fxbox-fetch-add! mh.prefix-evict-req-b 1 (memory-order acquire-release))
        (if (eq? (mutex-state mh.turn-mu) (current-thread))
          #t
          (:- (with-owned-mutex-wait mh.turn-mu
                (let ((had? (or (fx>= mh.prefix-slot-id 0) (fx>= mh.mt-slot-id 0) (fx> mh.live-kv-len 0))))
                  (%mg-drain-pending-evict-locked! mh)
                  had?))
              :boolean))))))

(def (metal-graph-span-prefix-cache-stats (h : metal-graph-span-handle)) => :list
  (using (mh h :- metal-graph-span-handle)
    (:- (with-owned-mutex-wait mh.turn-mu
          (%mg-drain-pending-evict-locked! mh)
          `((cached?       . ,(or (fx>= mh.prefix-slot-id 0) (fx>= mh.mt-slot-id 0) (fx> mh.live-kv-len 0)))
            (slot-id       . ,mh.prefix-slot-id)
            (mt-slot-id    . ,mh.mt-slot-id)
            (live-kv-len   . ,mh.live-kv-len)
            (epoch         . ,mh.prefix-slot-epoch)
            (prefix-len    . ,(fxmax (length mh.prefix-pf-toks) (fxmax (length mh.mt-pf-toks) mh.live-kv-len)))
            (hits          . ,mh.prefix-hits)
            (tokens-saved  . ,mh.prefix-tokens-saved)
            (evictions     . ,mh.prefix-evictions)))
        :list)))

(def (metal-graph-span-last-begin-stats (h : metal-graph-span-handle)) => :list
  (using (mh h :- metal-graph-span-handle)
    (:- (with-owned-mutex-wait mh.turn-mu
          `((prompt-tokens . ,mh.last-begin-ntok)
            (prefix-saved  . ,mh.last-begin-saved)
            (delta-prefill . ,mh.last-begin-delta)
            (begin-ms      . ,mh.last-begin-ms)))
        :list)))

(def (open-metal-graph-span-handle! (gguf-path : :string)
                                    (max-seq : :fixnum := 2048)
                                    (tok-path-opt #f)
                                    (fg-opt #f)
                                    (track-id : :symbol := 'primary-gen)
                                    (require-0ulp? : :boolean := #t))
  (let ((budget (residency-wave-guard-snapshot-budget #f #f #f fg-opt track-id)))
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
                         (lambda () (max 1048576 (file-info-size (file-info gguf-path))))))
                 (hid  (string->symbol
                         (string-append "mg-prefix-"
                                        (number->string
                                          (atomic-fxbox-fetch-add! %mg-hook-seq-b 1 (memory-order relaxed))))))
                 (cb   (residency-wave-guard-circuit-breaker))
                 (mh   (let-values (((et-nt ct-nt bl-nt) (model-session-turn-boundary-tokens sess #f))
                                    ((et-th ct-th _bl)   (model-session-turn-boundary-tokens sess #t)))
                         (make-metal-graph-span-handle
                           sess prog tenc bk (if (pair? eoss) eoss '(-1)) wb
                           fg-opt track-id 0 1 '()
                           (make-s32vector 64 0) (make-s32vector 64 -1) (make-u8vector 256 0)
                           (make-mutex 'metal-graph-span-handle)
                           (make-atomic-fxbox 0)
                           -1 0 '() '() "" #f -1 0 '()
                           (:- et-nt :fixnum) (:- et-th :fixnum)
                           (if (list? ct-nt) ct-nt '()) (if (list? ct-th) ct-th '()) (:- bl-nt :fixnum)
                           '() 0 0 0 0 0.0 0 0 0 0 (make-atomic-fxbox 0) hid (and (residency-circuit-breaker? cb) cb)))))
            (when (residency-circuit-breaker? cb)
              (circuit-breaker-register-evict-hook!
                (:- cb residency-breaker) hid
                (lambda () (metal-graph-span-evict-prefix-cache! mh))))
            (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 0 1)
            mh))))))

(def (close-metal-graph-span-handle! h) => :void
  (when (metal-graph-span-handle? h)
    (using (mh h :- metal-graph-span-handle)
      (when (fx= (atomic-fxbox-swap! mh.closed-b 1 (memory-order acquire-release)) 0)
        (when (residency-circuit-breaker? mh.evict-cb-opt)
          (circuit-breaker-unregister-evict-hook!
            (:- mh.evict-cb-opt residency-breaker) mh.evict-hook-id))
        (with-owned-mutex-wait mh.turn-mu
          (%mg-release-prefix-slot-locked! mh #f)
          (with-catch void (lambda () (model-session-close! mh.sess)))
          (set! mh.sess #f))
        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 8 1))))
  (void))

;; Prefill one ChatML `turns-wire` onto the live Metal graph session strictly
;; inside `ResidencyWaveGuard`. Uses zero-reset GPU KV+GDN prefix anchor reuse:
;;   - Fast Path A (Exact Prompt Wire Hit): 0 BPE tokenizations + 0 GPU prefill
;;     waves (~0.1 ms restore!), 100% 0-ULP exact greedy parity!
;;   - Fast Path B (Multi-Turn Extension Hit): 1 BPE tokenization + GPU delta
;;     prefill ONLY on newly appended suffix tokens!
;;   - Fast Path C (Cold Miss): 1 BPE tokenization + chunked prefill amortized
;;     by exact GPU wave count so circuit-breaker compute EWMA stays unbiased!
(def (metal-graph-span-begin-turn-wire! (h : metal-graph-span-handle)
                                        (wire : :string)
                                        (enable-thinking? : :boolean := #f)) => :boolean
  (using (mh h :- metal-graph-span-handle)
    (if (or (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
            (not mh.sess))
      #f
      (:- (with-owned-mutex-wait mh.turn-mu
            (%mg-drain-pending-evict-locked! mh)
        (let ((cur-cb (residency-wave-guard-circuit-breaker)))
          (when (and (residency-circuit-breaker? cur-cb) (not (eq? cur-cb mh.evict-cb-opt)))
            (when (residency-circuit-breaker? mh.evict-cb-opt)
              (circuit-breaker-unregister-evict-hook!
                (:- mh.evict-cb-opt residency-breaker) mh.evict-hook-id))
            (set! mh.evict-cb-opt cur-cb)
            (circuit-breaker-register-evict-hook!
              (:- cur-cb residency-breaker) mh.evict-hook-id
              (lambda () (metal-graph-span-evict-prefix-cache! mh)))))
        (let ((budget (residency-wave-guard-snapshot-budget #f #f #f mh.fg-opt mh.track-id)))
          (if (not (residency-wave-budget-admit-gpu-wave? budget))
            (begin
              (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
              #f)
            (let* ((t-beg0     (time->seconds (current-time)))
                   (clen       (length mh.prefix-pf-toks))
                   (mt-len     (length mh.mt-pf-toks))
                   (exact-hit? (and (eq? enable-thinking? mh.prefix-think?)
                                    (fx> (string-length mh.prefix-wire) 0)
                                    (string=? wire mh.prefix-wire)
                                    (pair? mh.prefix-full-toks)
                                    (or (fx>= mh.prefix-slot-id 0) (fx> mh.live-kv-len 0))))
                   (pids       (if exact-hit?
                                 mh.prefix-full-toks
                                 (model-session-encode-chat-tokens mh.sess wire enable-thinking?)))
                   (n-pids     (length pids))
                   (eph-tail   (if enable-thinking? mh.eph-tail-th mh.eph-tail-nt))
                   (new-anc    (fxmax 0 (fxmin (fx- n-pids 1) (fx- n-pids eph-tail))))
                   (nominal?   (eq? (residency-wave-budget-pressure budget) 'nominal))
                   (has-rec?   (and (gpu-prog-has-recurrent? mh.prog) #t))
                   (cur-pos    (:- (gpu-prog-pos mh.prog) :fixnum))
                   (live-ok?   (and (fx> mh.live-kv-len 0) (fx= cur-pos mh.live-kv-len)))
                   (live-toks  (if live-ok? (reverse mh.live-kv-rev) '()))
                   (live-lcp   (if (and live-ok? (fx> n-pids 1))
                                 (%mg-lcp-len live-toks pids (fx- n-pids 1))
                                 0))
                   ;; Priority 1: Exact prompt-end GDN+KV slot hit (`0` GPU prefill waves!)
                   (exact-slot? (and (fx>= mh.prefix-slot-id 0)
                                     (fx> clen 0) (fx= clen (fx- n-pids 1))
                                     (or exact-hit? (%mg-list-prefix? mh.prefix-pf-toks pids))))
                   ;; Priority 2: Pre-think multi-turn GDN+KV anchor hit (reuses ALL prior turns on GDN+GQA!)
                   (mt-slot?    (and (not exact-slot?)
                                     (fx>= mh.mt-slot-id 0)
                                     (fx> mt-len 0) (fx< mt-len n-pids)
                                     (%mg-list-prefix? mh.mt-pf-toks pids)))
                   ;; Priority 3: Exact live-cursor or zero-blit GQA causal prefix rewind
                   (live-exact? (and (not exact-slot?) (not mt-slot?)
                                     live-ok? (fx> live-lcp 0) (fx= live-lcp mh.live-kv-len)))
                   (gqa-rewind? (and (not exact-slot?) (not mt-slot?) (not live-exact?)
                                     live-ok? (not has-rec?) (fx> live-lcp 0) (fx< live-lcp mh.live-kv-len)))
                   ;; Priority 4: Prompt-end slot as strict prefix (non-think templates)
                   (slot-pfx?   (and (not exact-slot?) (not mt-slot?) (not live-exact?) (not gqa-rewind?)
                                     (fx>= mh.prefix-slot-id 0)
                                     (fx> clen 0) (fx< clen n-pids)
                                     (%mg-list-prefix? mh.prefix-pf-toks pids)))
                   (waves-box   (box 0))
                   (snap-mt!
                     (lambda ()
                       (when (and nominal? (fx> new-anc 0) (fx> n-pids 1))
                         (let* ((pool   (model-session-gdn-pool mh.sess))
                                (old-mt mh.mt-slot-id)
                                (nep    (fx+ mh.mt-slot-epoch 1))
                                (nsid   (with-catch (lambda (_e) -1)
                                          (lambda ()
                                            (gdn-pool-alloc-and-snapshot-async!
                                              pool -1 nep (list-ref pids new-anc))))))
                           (when (fx>= (:- nsid :fixnum) 0)
                             (when (fx>= old-mt 0)
                               (with-catch void (lambda () (gdn-pool-release-slot! pool old-mt))))
                             (set! mh.mt-slot-id (:- nsid :fixnum))
                             (set! mh.mt-slot-epoch nep)
                             (set! mh.mt-pf-toks (%mg-list-take pids new-anc)))))))
                   (res
                    (residency-wave-guard-execute!
                      (lambda ()
                        (let ((pool (model-session-gdn-pool mh.sess))
                              (run-cold!
                                (lambda ()
                                  (%mg-release-prefix-slot-locked! mh #f)
                                  (set-box! waves-box (fxmax 1 (fxquotient (fx+ (fxmax 0 (fx- n-pids 1)) 31) 32)))
                                  (let-values (((tot sv) (model-session-continue-encoded-with-anchor! mh.sess pids 0 new-anc snap-mt!)))
                                    (cons (:- tot :fixnum) (:- sv :fixnum)))))
                              (run-from!
                                (lambda (pos snap?)
                                  (let ((dpf (fxmax 0 (fx- n-pids pos 1))))
                                    (set-box! waves-box (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 31) 32)))
                                    (let-values (((tot sv) (model-session-continue-encoded-with-anchor! mh.sess pids pos (if snap? new-anc pos) (and snap? snap-mt!))))
                                      (cons (:- tot :fixnum) (:- sv :fixnum)))))))
                          (cond
                            (exact-slot?
                             (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot-async! pool mh.prefix-slot-id 0 mh.prefix-slot-epoch)))
                               (if (fx= (:- rc :fixnum) 0) (run-from! clen #f) (run-cold!))))
                            (mt-slot?
                             (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot-async! pool mh.mt-slot-id 0 mh.mt-slot-epoch)))
                               (if (fx= (:- rc :fixnum) 0) (run-from! mt-len (fx> new-anc mt-len)) (run-cold!))))
                            ((or live-exact? gqa-rewind?)
                             (when gqa-rewind? (gpu-prog-set-pos! mh.prog live-lcp))
                             (run-from! live-lcp (fx> new-anc live-lcp)))
                            (slot-pfx?
                             (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot-async! pool mh.prefix-slot-id 0 mh.prefix-slot-epoch)))
                               (if (fx= (:- rc :fixnum) 0) (run-from! clen (fx> new-anc clen)) (run-cold!))))
                            (else (run-cold!)))))
                      (lambda (_deny)
                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                        (cons -99 0))
                      mh.fg-opt mh.track-id #f waves-box))
                   (ntok  (:- (car res) :fixnum))
                   (saved (:- (cdr res) :fixnum))
                   (beg-ms (* (- (time->seconds (current-time)) t-beg0) 1000.0)))
              (if (fx<= ntok 0)
                #f
                (let* ((out-pids (model-session-last-prompt-ids mh.sess))
                       (op-len   (if (list? out-pids) (length out-pids) 0))
                       (ftok     (:- (model-session-next-input-tok mh.sess) :fixnum))
                       (delta    (fxmax 0 (fx- ntok saved))))
                  (set! mh.prompt-toks (if (list? out-pids) out-pids '()))
                  (set! mh.pending-tok ftok)
                  (set! mh.step-seed 1)
                  ;; Maintain exact live GPU KV+GDN cursor `[0 .. op-len - 2]` (`length == gpu-prog-pos`)
                  (if (fx> op-len 1)
                    (begin
                      (set! mh.live-kv-rev (%mg-list-take-rev out-pids (fx- op-len 1)))
                      (set! mh.live-kv-len (fx- op-len 1)))
                    (begin
                      (set! mh.live-kv-rev '())
                      (set! mh.live-kv-len 0)))
                  (set! mh.prefix-full-toks (if (list? out-pids) out-pids '()))
                  (set! mh.prefix-wire wire)
                  (set! mh.prefix-think? enable-thinking?)
                  (set! mh.last-begin-ntok ntok)
                  (set! mh.last-begin-saved saved)
                  (set! mh.last-begin-delta delta)
                  (set! mh.last-begin-ms beg-ms)
                  (if (fx> saved 0)
                    (begin
                      (set! mh.prefix-hits (fx+ mh.prefix-hits 1))
                      (set! mh.prefix-tokens-saved (fx+ mh.prefix-tokens-saved saved))
                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 11 1)
                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 12 saved)
                      (when (fx> delta 0)
                        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 9 delta)))
                    (begin
                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 9 ntok)
                      ;; Async snapshot exact prompt-end slot for 0-wave same-prompt repeat hits!
                      (%mg-drain-pending-evict-locked! mh)
                      (when (and nominal? (list? out-pids) (fx> op-len 1))
                        (let* ((pool    (model-session-gdn-pool mh.sess))
                               (old-ex  mh.prefix-slot-id)
                               (next-ep (fx+ mh.prefix-slot-epoch 1))
                               (sid     (with-catch (lambda (_e) -1)
                                          (lambda ()
                                            (gdn-pool-alloc-and-snapshot-async!
                                              pool -1 next-ep ftok)))))
                          (when (fx>= (:- sid :fixnum) 0)
                            (when (fx>= old-ex 0)
                              (with-catch void (lambda () (gdn-pool-release-slot! pool old-ex))))
                            (set! mh.prefix-slot-id (:- sid :fixnum))
                            (set! mh.prefix-slot-epoch next-ep)
                            (set! mh.prefix-pf-toks (%mg-list-take out-pids (fx- op-len 1))))))))
                  (%mg-drain-pending-evict-locked! mh)
                  #t))))))
          :boolean))))

(def (metal-graph-span-begin-turn! (h : metal-graph-span-handle)
                                   (user-text : :string)
                                   (enable-thinking? : :boolean := #f)) => :boolean
  (metal-graph-span-begin-turn-wire! h (string-append "\x01;user\x02;" user-text) enable-thinking?))

(def (metal-graph-span-begin-turn-messages! (h : metal-graph-span-handle)
                                            (messages : :list)
                                            (enable-thinking? : :boolean := #f)) => :boolean
  (let ((wire
         (let lp ((xs messages) (parts '()))
           => :string
           (if (null? xs)
             (:- (apply string-append (reverse parts)) :string)
             (let* ((m (car xs))
                    (role (if (pair? m) (:- (car m) :string) "user"))
                    (txt  (if (pair? m) (:- (cdr m) :string) "")))
               (lp (cdr xs) (cons (string-append "\x01;" role "\x02;" txt) parts)))))))
    (metal-graph-span-begin-turn-wire! h wire enable-thinking?)))

;; Continuation-Native Live-Cursor Multi-Turn Append: appends ONLY the role boundary
;; + new `user-text` directly onto the ALREADY-LIVE GPU KV+GDN cursor (ZERO reset,
;; ZERO GDN restore blit, ZERO re-prefill of the previous assistant reply `A_{t-1}`!).
(def (metal-graph-span-continue-user-turn! (h : metal-graph-span-handle)
                                           (user-text : :string)
                                           (enable-thinking? : :boolean := #f)) => :boolean
  (using (mh h :- metal-graph-span-handle)
    (if (or (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
            (not mh.sess)
            (fx<= mh.live-kv-len 0))
      (metal-graph-span-begin-turn! h user-text enable-thinking?)
      (:- (with-owned-mutex-wait mh.turn-mu
            (%mg-drain-pending-evict-locked! mh)
            (let ((budget (residency-wave-guard-snapshot-budget #f #f #f mh.fg-opt mh.track-id))
                  (cur-pos (:- (gpu-prog-pos mh.prog) :fixnum)))
              (cond
                ((not (residency-wave-budget-admit-gpu-wave? budget))
                 (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                 #f)
                ((not (fx= cur-pos mh.live-kv-len)) #f)
                (else
                 (let* ((t0       (time->seconds (current-time)))
                        (ctoks    (if enable-thinking? mh.close-toks-th mh.close-toks-nt))
                        (u-enc    (model-session-encode-chat-tokens
                                    mh.sess (string-append "\x01;user\x02;" user-text) enable-thinking?))
                        (u-delta  (if (and (fx> mh.bos-len 0) (pair? u-enc)) (cdr u-enc) u-enc))
                        (is-eos?  (and (memv mh.pending-tok mh.eos-ids) #t))
                        (delta    (if is-eos?
                                    (append ctoks u-delta)
                                    (cons mh.pending-tok (append ctoks u-delta))))
                        (dlen     (length delta))
                        (pf-cnt   (fxmax 0 (fx- dlen 1)))
                        (pf-delta (%mg-list-take delta pf-cnt))
                        (last-tok (:- (list-ref delta pf-cnt) :fixnum))
                        (wbox     (box (if (fx<= pf-cnt 0) 0 (fxquotient (fx+ pf-cnt 31) 32))))
                        (ok?      (residency-wave-guard-execute!
                                    (lambda ()
                                      (when (fx> pf-cnt 0)
                                        (model-session-forward-hidden! mh.sess pf-delta 32))
                                      #t)
                                    (lambda (_d)
                                      (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 7 1)
                                      #f)
                                    mh.fg-opt mh.track-id #f wbox))
                        (beg-ms   (* (- (time->seconds (current-time)) t0) 1000.0)))
                   (if (not ok?)
                     #f
                     (let* ((saved   mh.live-kv-len)
                            (new-rev (let lp ((xs pf-delta) (acc mh.live-kv-rev :- :list)) => :list
                                       (if (null? xs) acc (lp (cdr xs) (cons (car xs) acc)))))
                            (new-len (fx+ saved pf-cnt))
                            (tot     (fx+ new-len 1))
                            (full-p  (append (reverse new-rev) (list last-tok))))
                       (set! mh.live-kv-rev new-rev)
                       (set! mh.live-kv-len new-len)
                       (set! mh.pending-tok last-tok)
                       (set! mh.prompt-toks full-p)
                       (set! mh.step-seed 1)
                       (set! mh.prefix-full-toks full-p)
                       (set! mh.prefix-wire "")
                       (set! mh.last-begin-ntok tot)
                       (set! mh.last-begin-saved saved)
                       (set! mh.last-begin-delta dlen)
                       (set! mh.last-begin-ms beg-ms)
                       (set! mh.prefix-hits (fx+ mh.prefix-hits 1))
                       (set! mh.prefix-tokens-saved (fx+ mh.prefix-tokens-saved saved))
                       (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 11 1)
                       (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 12 saved)
                       (when (fx> dlen 0)
                         (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 9 dlen))
                       (%mg-drain-pending-evict-locked! mh)
                       #t)))))))
          :boolean))))

(def (metal-graph-span-prompt-tokens (h : metal-graph-span-handle)) => :list (metal-graph-span-handle-prompt-toks h))
(def (metal-graph-span-first-tok (h : metal-graph-span-handle)) => :fixnum (metal-graph-span-handle-pending-tok h))
(def (metal-graph-span-eos-ids (h : metal-graph-span-handle)) => :list (metal-graph-span-handle-eos-ids h))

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
        (%mg-drain-pending-evict-locked! mh)
        (let* ((sn     (fxmax 0 (:- sync-n :fixnum)))
               (dn     (fxmax 0 (:- draft-n :fixnum)))
               (budget (residency-wave-guard-snapshot-budget #f (fxmax 1 dn) #f mh.fg-opt mh.track-id)))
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
                           (let rec ((i 0 :- :fixnum))
                             (when (fx< i sn)
                               (set! mh.live-kv-rev (cons (s32vector-ref mh.toks-in i) mh.live-kv-rev))
                               (rec (fx+ i 1))))
                           (set! mh.live-kv-len (fx+ mh.live-kv-len sn))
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
                                                 (fxmin 31 seq-rem))))
                       ;; Apple Silicon measured Pareto tile alignment (`openjev-4b` Q4_0):
                       ;; snap anti-tile cliffs [8..10]->7 (B=8) and [16..26]->15 (B=16, 213 tok/s),
                       ;; unlocking [27..31] (B=28..32, 248 tok/s) when full horizon is confident!
                       (eff-dn  (cond
                                  ((and (fx>= raw-dn 8) (fx<= raw-dn 10)) 7)
                                  ((and (fx>= raw-dn 16) (fx<= raw-dn 26)) 15)
                                  (else raw-dn)))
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
                            (set! mh.live-kv-rev (cons mh.pending-tok mh.live-kv-rev))
                            (set! mh.live-kv-len (fx+ mh.live-kv-len 1))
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
                              (let rec ((i 0 :- :fixnum))
                                (when (fx< i na)
                                  (set! mh.live-kv-rev (cons (s32vector-ref mh.toks-in i) mh.live-kv-rev))
                                  (rec (fx+ i 1))))
                              (set! mh.live-kv-len (fx+ mh.live-kv-len na))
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
        (let* ((budget (residency-wave-guard-snapshot-budget bn #f #f mh.fg-opt mh.track-id))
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

(implement WaveActuatorIface metal-graph-span-handle (exec-coalesced-wave! %mg-exec-coalesced-wave!))
(implement BatchedWaveActuatorIface metal-graph-span-handle (exec-batched-mcone-wave! %mg-exec-batched-mcone-wave!))
(def (metal-graph-span-wave-actuator (h : metal-graph-span-handle)) (WaveActuatorIface h))
(def (metal-graph-span-batched-actuator (h : metal-graph-span-handle)) (BatchedWaveActuatorIface h))

;; ============================================================================
;; 3. Reference 1-Token Sequential Greedy Baseline on Real Metal Graph
;; ============================================================================

(def (%run-mg-seq-loop! (h : metal-graph-span-handle) (max-tokens : :fixnum) (t0 : :flonum))
  (using (mh h :- metal-graph-span-handle)
    (let* ((bk      (:- mh.backend decode-backend))
           (step-fn (decode-backend-step-fn bk))
           (dec-fn  (metal-graph-span-decode-piece-fn h))
           (eoss    mh.eos-ids)
           (t-dec0  (time->seconds (current-time))))
      (let lp ((step 0 :- :fixnum) (in-tok mh.pending-tok :- :fixnum) (ids-rev '()) (parts-rev '()))
        (if (fx>= step max-tokens)
          (values (apply string-append (reverse parts-rev)) (reverse ids-rev) step
                  (* (- (time->seconds (current-time)) t-dec0) 1000.0)
                  (* (- (time->seconds (current-time)) t0) 1000.0))
          (let-values (((nt nanf) (step-fn in-tok 0.0 (fx+ 1 step))))
            (when (and (fx>= nt 0) (fx= nanf 0))
              (set! mh.live-kv-rev (cons in-tok mh.live-kv-rev))
              (set! mh.live-kv-len (fx+ mh.live-kv-len 1)))
            (if (or (fx< nt 0) (not (fx= nanf 0)) (and (memv nt eoss) #t))
              (values (apply string-append (reverse parts-rev)) (reverse ids-rev) (fx+ step 1)
                      (* (- (time->seconds (current-time)) t-dec0) 1000.0)
                      (* (- (time->seconds (current-time)) t0) 1000.0))
              (lp (fx+ step 1) nt (cons nt ids-rev) (cons (dec-fn nt) parts-rev)))))))))

(def (run-metal-graph-sequential-baseline-encoded! (h : metal-graph-span-handle)
                                                   (pids : :list)
                                                   (max-tokens : :fixnum))
  (let ((t0 (time->seconds (current-time))))
    (using (mh h :- metal-graph-span-handle)
      (with-owned-mutex-wait mh.turn-mu
        (%mg-release-prefix-slot-locked! mh #t)
        (let ((nt (:- (model-session-begin-chat-with-encoded-tokens! mh.sess pids) :fixnum)))
          (when (fx<= nt 0) (error "run-metal-graph-sequential-baseline-encoded!: prefill failed"))
          (set! mh.pending-tok (:- (model-session-next-input-tok mh.sess) :fixnum))
          (set! mh.live-kv-rev (%mg-list-take-rev pids (fx- (length pids) 1)))
          (set! mh.live-kv-len (fx- (length pids) 1)))))
    (%run-mg-seq-loop! h max-tokens t0)))

(def (run-metal-graph-sequential-baseline-wire! (h : metal-graph-span-handle) (turns-wire : :string) (max-tokens : :fixnum) (enable-thinking? : :boolean := #f))
  (let ((t0 (time->seconds (current-time))))
    (unless (metal-graph-span-begin-turn-wire! h turns-wire enable-thinking?)
      (error "run-metal-graph-sequential-baseline-wire!: begin-turn failed"))
    (%run-mg-seq-loop! h max-tokens t0)))

(def (run-metal-graph-sequential-baseline! (h : metal-graph-span-handle) (user-text : :string) (max-tokens : :fixnum) (enable-thinking? : :boolean := #f))
  (run-metal-graph-sequential-baseline-wire! h (string-append "\x01;user\x02;" user-text) max-tokens enable-thinking?))
