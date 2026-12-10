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
;;;            borrows, dual-anchor async GDN+KV multi-turn continuation,
;;;            Zero-Copy Shadow-DRAM Anchor Convergence (`REQ-DELC-43`),
;;;            and `'critical`/hibernated fail-closed denial.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`,
;;; ZERO raw `mutex-lock!`, ZERO `thread-sleep!`.

(import :std/interface
        :std/sync/atomic
        :std/sync/mutex-guard
        :clan/poo/object
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/epistemic-wave-governor
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/runtime/decode/metal-wave-actuator
        :tao3k/kontinuum/runtime/decode/engine
        :tao3k/kontinuum/runtime/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/metal-shadow-anchor-bridge
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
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
  metal-graph-span-begin-structured-turn!
  metal-graph-span-continue-user-turn!
  metal-graph-span-last-begin-stats
  metal-graph-span-evict-prefix-cache!
  metal-graph-span-prefix-cache-stats
  metal-graph-span-shadow-anchor-coord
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
   ;; Dual-anchor zero-reset GPU KV+GDN state (exact prompt-end + pre-think multi-turn)
   (prefix-slot-id       : :fixnum)
   (prefix-slot-epoch    : :fixnum)
   (prefix-pf-toks       : :list)
   (prefix-full-toks     : :list)
   (prefix-wire          : :string)
   (prefix-think?        : :boolean)
   (mt-slot-id : :fixnum) (mt-slot-epoch : :fixnum) (mt-pf-toks : :list)
   (eph-tail-nt : :fixnum) (eph-tail-th : :fixnum)
   (close-toks-nt : :list) (close-toks-th : :list) (bos-len : :fixnum)
   (live-kv-rev : :list) (live-kv-len : :fixnum)
   (last-begin-ntok : :fixnum) (last-begin-saved : :fixnum)
   (last-begin-delta : :fixnum) (last-begin-ms : :flonum)
   (prefix-hits : :fixnum) (prefix-tokens-saved : :fixnum)
   (prefix-evictions : :fixnum) (prefix-evict-ack : :fixnum)
   prefix-evict-req-b (evict-hook-id : :symbol) evict-cb-b
   shadow-coord (session-id : :string) (tenant-id : :string)
   (domain-tag : :string) (policy-seal : :string)
   (shadow-demotions : :fixnum) (shadow-resumes : :fixnum)
   (compositional-resumes : :fixnum) (anchor-advances : :fixnum) wave-gov)
  final: #t)

(def (%mg-live-locked? (mh : metal-graph-span-handle)) => :boolean
  (and (fx= (atomic-fxbox-ref (metal-graph-span-handle-closed-b mh) (memory-order acquire)) 0)
       (if (metal-graph-span-handle-sess mh) #t #f)))

;; RT-120b: Dynamically size `toks-in` for arbitrary DFA forced-span lengths.
(def (%mg-ensure-toks-in! (mh : metal-graph-span-handle) (need : :fixnum)) => :s32vector
  (let ((cur (metal-graph-span-handle-toks-in mh)))
    (if (fx<= need (s32vector-length cur))
      cur
      (let* ((cap (fxmax need (fx* (s32vector-length cur) 2)))
             (nv  (make-s32vector cap 0)))
        (set! (metal-graph-span-handle-toks-in mh) nv)
        nv))))

;; RT-124: Sync circuit-breaker eviction hook OUTSIDE `mh.turn-mu` (lock-order safe).
(def (%mg-sync-breaker-hook! (mh : metal-graph-span-handle)) => :void
  (let* ((cur-cb (residency-wave-guard-circuit-breaker))
         (cb-val (and (residency-circuit-breaker? cur-cb) cur-cb))
         (old-cb (atomic-box-ref (metal-graph-span-handle-evict-cb-b mh) (memory-order acquire))))
    (when (and cb-val (not (eq? cb-val old-cb))
               (fx= (atomic-fxbox-ref (metal-graph-span-handle-closed-b mh) (memory-order acquire)) 0))
      (when (atomic-box-compare-and-swap! (metal-graph-span-handle-evict-cb-b mh) old-cb cb-val)
        (when (residency-circuit-breaker? old-cb)
          (circuit-breaker-unregister-evict-hook!
            (:- old-cb residency-breaker) (metal-graph-span-handle-evict-hook-id mh)))
        (circuit-breaker-register-evict-hook!
          (:- cb-val residency-breaker) (metal-graph-span-handle-evict-hook-id mh)
          (lambda () (metal-graph-span-evict-prefix-cache! mh))))))
  (void))

;; RT-122 / RT-124: Zero-copy Shadow-DRAM demotion strictly OUTSIDE `mh.turn-mu`.
(def (%mg-demote-shadow-off-lock! (mh : metal-graph-span-handle)) => :void
  (let ((sc (metal-graph-span-handle-shadow-coord mh)))
    (when (metal-shadow-anchor-coordinator? sc)
      (with-catch void
        (lambda () (.call sc .demote-on-breaker-trip! (metal-graph-span-handle-session-id mh))))))
  (void))

(def (%mg-list-take xs (k : :fixnum)) => :list
  (let lp ((cur xs) (n k) (acc '())) => :list
    (if (or (fx<= n 0) (null? cur)) (reverse acc) (lp (cdr cur) (fx- n 1) (cons (car cur) acc)))))

(def (%mg-list-prefix? pref xs) => :boolean
  (let lp ((a pref) (b xs)) => :boolean
    (cond ((null? a) #t) ((null? b) #f)
          ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (lp (cdr a) (cdr b))) (else #f))))

(def (%mg-lcp-len (a : :list) (b : :list) (limit : :fixnum)) => :fixnum
  (let lp ((xs a) (ys b) (k 0 :- :fixnum)) => :fixnum
    (if (or (fx>= k limit) (null? xs) (null? ys)
            (not (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum))))
      k (lp (cdr xs) (cdr ys) (fx+ k 1)))))

(def (%mg-list-take-rev (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (n k) (acc '() :- :list)) => :list
    (if (or (fx<= n 0) (null? cur)) acc (lp (cdr cur) (fx- n 1) (cons (car cur) acc)))))

(def (%mg-trec! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink slot delta) (void))

(def (%mg-capture-prompt-end-slot-locked! (mh : metal-graph-span-handle)
                                          (out-pids : :list) (op-len : :fixnum)
                                          (ftok : :fixnum) (advance? : :boolean))
  (using (m mh :- metal-graph-span-handle)
    (let* ((pool    (model-session-gdn-pool m.sess))
           (old-ex  m.prefix-slot-id)
           (next-ep (fx+ m.prefix-slot-epoch 1))
           (sid     (with-catch (lambda (_e) -1)
                      (lambda () (gdn-pool-alloc-and-snapshot-async! pool -1 next-ep ftok)))))
      (if (fx< (:- sid :fixnum) 0)
        #f
        (begin
          (when (fx>= old-ex 0)
            (with-catch void (lambda () (gdn-pool-release-slot! pool old-ex))))
          (let ((pf-toks (%mg-list-take out-pids (fx- op-len 1))))
            (set! m.prefix-slot-id (:- sid :fixnum))
            (set! m.prefix-slot-epoch next-ep)
            (set! m.prefix-pf-toks pf-toks)
            (when advance? (set! m.anchor-advances (fx+ m.anchor-advances 1)))
            (list (:- sid :fixnum) next-ep pf-toks)))))))

(def (%mg-release-prefix-slot-locked! (mh : metal-graph-span-handle) (count-evict? : :boolean)) => :boolean
  (using (m mh :- metal-graph-span-handle)
    (let* ((sid m.prefix-slot-id) (msid m.mt-slot-id)
           (had? (or (fx>= sid 0) (fx>= msid 0) (fx> m.live-kv-len 0))))
      (when m.sess
        (let ((pool (model-session-gdn-pool m.sess)))
          (when (fx>= sid 0) (with-catch void (lambda () (gdn-pool-release-slot! pool sid))))
          (when (fx>= msid 0) (with-catch void (lambda () (gdn-pool-release-slot! pool msid))))))
      (set! m.prefix-slot-id -1) (set! m.prefix-pf-toks '()) (set! m.prefix-full-toks '())
      (set! m.prefix-wire "") (set! m.prefix-think? #f) (set! m.mt-slot-id -1) (set! m.mt-pf-toks '())
      (when count-evict?
        (set! m.live-kv-rev '()) (set! m.live-kv-len 0)
        (when m.sess (with-catch void (lambda () (model-session-reset! m.sess)))))
      (when (and had? count-evict?)
        (set! m.prefix-evictions (fx+ m.prefix-evictions 1))
        (when (metal-shadow-anchor-coordinator? m.shadow-coord)
          (set! m.shadow-demotions (fx+ m.shadow-demotions 1)))
        (%mg-trec! 13 1))
      had?)))

(def (%mg-drain-pending-evict-locked! (mh : metal-graph-span-handle)) => :boolean
  (let ((req (:- (atomic-fxbox-ref (metal-graph-span-handle-prefix-evict-req-b mh) (memory-order acquire)) :fixnum)))
    (if (not (fx= req (metal-graph-span-handle-prefix-evict-ack mh)))
      (begin (set! (metal-graph-span-handle-prefix-evict-ack mh) req) (%mg-release-prefix-slot-locked! mh #t))
      #f)))

(def (metal-graph-span-evict-prefix-cache! (h : metal-graph-span-handle)) => :boolean
  (using (mh h :- metal-graph-span-handle)
    (if (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
      #f
      (begin
        (atomic-fxbox-fetch-add! mh.prefix-evict-req-b 1 (memory-order acquire-release))
        (if (eq? (mutex-state mh.turn-mu) (current-thread))
          (begin (%mg-demote-shadow-off-lock! mh) #t)
          (let ((had? (:- (with-owned-mutex-wait mh.turn-mu
                            (if (not (%mg-live-locked? mh)) #f
                              (let ((was? (or (fx>= mh.prefix-slot-id 0) (fx>= mh.mt-slot-id 0) (fx> mh.live-kv-len 0))))
                                (%mg-drain-pending-evict-locked! mh) was?))) :boolean)))
            (when had? (%mg-demote-shadow-off-lock! mh))
            had?))))))

(def (metal-graph-span-shadow-anchor-coord (h : metal-graph-span-handle)) (metal-graph-span-handle-shadow-coord h))

(def (metal-graph-span-prefix-cache-stats (h : metal-graph-span-handle)) => :list
  (using (mh h :- metal-graph-span-handle)
    (let-values (((evicted? base-stats)
                  (with-owned-mutex-wait mh.turn-mu
                    (values (%mg-drain-pending-evict-locked! mh)
                            `((cached? . ,(or (fx>= mh.prefix-slot-id 0) (fx>= mh.mt-slot-id 0) (fx> mh.live-kv-len 0)))
                              (slot-id . ,mh.prefix-slot-id) (mt-slot-id . ,mh.mt-slot-id)
                              (live-kv-len . ,mh.live-kv-len) (epoch . ,mh.prefix-slot-epoch)
                              (prefix-len . ,(fxmax (length mh.prefix-pf-toks) (fxmax (length mh.mt-pf-toks) mh.live-kv-len)))
                              (hits . ,mh.prefix-hits) (tokens-saved . ,mh.prefix-tokens-saved)
                              (evictions . ,mh.prefix-evictions) (shadow-demotions . ,mh.shadow-demotions)
                              (shadow-resumes . ,mh.shadow-resumes) (compositional-resumes . ,mh.compositional-resumes)
                              (anchor-advances . ,mh.anchor-advances))))))
      (when evicted? (%mg-demote-shadow-off-lock! mh))
      (let* ((sc mh.shadow-coord)
             (sinfo (and (metal-shadow-anchor-coordinator? sc)
                         (with-catch (lambda (_e) #f) (lambda () (.call sc .session-info mh.session-id)))))
             (sh? (and (pair? sinfo) (let ((t (cdr (assq 'tier sinfo)))) (or (eq? t 'dual-shadow) (eq? t 'dram-only))))))
        (append base-stats `((shadow-cached? . ,(if sh? #t #f))))))))

(def (metal-graph-span-last-begin-stats (h : metal-graph-span-handle)) => :list
  (using (mh h :- metal-graph-span-handle)
    (:- (with-owned-mutex-wait mh.turn-mu
          `((prompt-tokens . ,mh.last-begin-ntok) (prefix-saved . ,mh.last-begin-saved)
            (delta-prefill . ,mh.last-begin-delta) (begin-ms . ,mh.last-begin-ms)))
        :list)))

(def (open-metal-graph-span-handle! (gguf-path : :string)
                                    (max-seq : :fixnum := 2048)
                                    (tok-path-opt #f)
                                    (fg-opt #f)
                                    (track-id : :symbol := 'primary-gen)
                                    (require-0ulp? : :boolean := #t)
                                    (shadow-coord-opt #f)
                                    (tenant-id : :string := "default-tenant")
                                    (domain-tag : :string := "metal-graph-default")
                                    (policy-seal : :string := "default-seal-v1"))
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
                 (seq-n (atomic-fxbox-fetch-add! %mg-hook-seq-b 1 (memory-order relaxed)))
                 (sid-s (string-append "mg-prefix-" (number->string seq-n)))
                 (hid  (string->symbol sid-s))
                 (cb   (residency-wave-guard-circuit-breaker))
                 (sc   (cond
                         ((metal-shadow-anchor-coordinator? shadow-coord-opt) shadow-coord-opt)
                         ((metal-shadow-anchor-coordinator? (memory-governor-shadow-anchor-coord))
                          (memory-governor-shadow-anchor-coord))
                         (else (make-metal-shadow-anchor-coordinator))))
                 (mh   (let-values (((et-nt ct-nt bl-nt) (model-session-turn-boundary-tokens sess #f))
                                    ((et-th ct-th _bl)   (model-session-turn-boundary-tokens sess #t)))
                         (make-metal-graph-span-handle
                           sess prog tenc bk (if (pair? eoss) eoss '(-1)) wb
                           fg-opt track-id 0 1 '()
                           (make-s32vector 64 0) (make-s32vector 64 -1) (make-u8vector 256 0)
                           (make-mutex 'metal-graph-span-handle) (make-atomic-fxbox 0)
                           -1 0 '() '() "" #f -1 0 '()
                           (:- et-nt :fixnum) (:- et-th :fixnum)
                           (if (list? ct-nt) ct-nt '()) (if (list? ct-th) ct-th '()) (:- bl-nt :fixnum)
                           '() 0 0 0 0 0.0 0 0 0 0 (make-atomic-fxbox 0) hid
                           (make-atomic-box (and (residency-circuit-breaker? cb) cb))
                           sc sid-s tenant-id domain-tag policy-seal 0 0 0 0
                           (create-epistemic-wave-governor 'metal-graph-wave-governor)))))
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
        ;; RT-124: Unregister breaker hook atomically OUTSIDE `mh.turn-mu`!
        (let ((old-cb (atomic-box-swap! mh.evict-cb-b #f (memory-order acquire-release))))
          (when (residency-circuit-breaker? old-cb)
            (circuit-breaker-unregister-evict-hook!
              (:- old-cb residency-breaker) mh.evict-hook-id)))
        (with-owned-mutex-wait mh.turn-mu
          (%mg-release-prefix-slot-locked! mh #f)
          (when mh.sess
            (with-catch void (lambda () (model-session-close! mh.sess)))
            (set! mh.sess #f)))
        (when (metal-shadow-anchor-coordinator? mh.shadow-coord)
          (with-catch void (lambda () (.call mh.shadow-coord .retire-session! mh.session-id))))
        (when (epistemic-wave-governor? mh.wave-gov)
          (epistemic-wave-governor-close! mh.wave-gov))
        (telemetry-sink-record-slot! default-metal-span-actuator-telemetry-sink 8 1))))
  (void))

(def (%mg-continue! (mh : metal-graph-span-handle) (pids : :list) (pfx-len : :fixnum)
                    (anc-pos : :fixnum) snap-fn waves-box)
  (let ((dpf (fxmax 0 (fx- (length pids) pfx-len 1))))
    (set-box! waves-box (if (fx<= dpf 0) 0 (fxquotient (fx+ dpf 7) 8)))
    (let-values (((tot sv) (model-session-continue-encoded-with-anchor!
                             (metal-graph-span-handle-sess mh) pids pfx-len anc-pos snap-fn)))
      (cons (:- tot :fixnum) (:- sv :fixnum)))))

(def (%mg-begin-turn-wire-core! (h : metal-graph-span-handle) (wire : :string)
                                (enable-thinking? : :boolean) block-specs-opt
                                (seam-defuse-tokens : :fixnum)
                                tenant-id-opt domain-tag-opt policy-seal-opt) => :boolean
  (using (mh h :- metal-graph-span-handle)
    (if (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
      #f
      (begin
        (%mg-sync-breaker-hook! mh)
        (let* ((eff-tid (if (string? tenant-id-opt) tenant-id-opt mh.tenant-id))
               (eff-dt  (if (string? domain-tag-opt) domain-tag-opt mh.domain-tag))
               (eff-ps  (if (string? policy-seal-opt) policy-seal-opt mh.policy-seal))
               (sc      mh.shadow-coord))
          (let-values (((ok? ev-demote? cap-args)
                        (with-owned-mutex-wait mh.turn-mu
                          (if (not (%mg-live-locked? mh))
                            (values #f #f #f)
                            (let* ((ev-d?  (%mg-drain-pending-evict-locked! mh))
                                   (budget (residency-wave-guard-snapshot-budget #f #f #f mh.fg-opt mh.track-id)))
                              (if (not (residency-wave-budget-admit-gpu-wave? budget))
                                (begin (%mg-trec! 7 1) (values #f ev-d? #f))
                                (let* ((t-beg0     (time->seconds (current-time)))
                                       (clen       (length mh.prefix-pf-toks))
                                       (mt-len     (length mh.mt-pf-toks))
                                       (exact-hit? (and (eq? enable-thinking? mh.prefix-think?)
                                                        (fx> (string-length mh.prefix-wire) 0)
                                                        (string=? wire mh.prefix-wire)
                                                        (pair? mh.prefix-full-toks)
                                                        (or (fx>= mh.prefix-slot-id 0) (fx> mh.live-kv-len 0))))
                                       (pids       (if exact-hit? mh.prefix-full-toks
                                                     (model-session-encode-chat-tokens mh.sess wire enable-thinking?)))
                                       (n-pids     (length pids))
                                       (splan      (and (metal-shadow-anchor-coordinator? sc)
                                                        (with-catch (lambda (_e) #f)
                                                          (lambda ()
                                                            (.call sc .plan-turn-resume
                                                                   mh.session-id eff-tid eff-dt eff-ps
                                                                   pids block-specs-opt seam-defuse-tokens)))))
                                       (pmode      (if (metal-turn-resume-plan? splan)
                                                     (metal-turn-resume-plan-mode splan) 'cold-full-prefill))
                                       (tenant-ok? (not (and (metal-turn-resume-plan? splan)
                                                             (eq? (metal-turn-resume-plan-reason splan) 'tenant-isolation-denied))))
                                       (eph-tail   (if enable-thinking? mh.eph-tail-th mh.eph-tail-nt))
                                       (new-anc    (fxmax 0 (fxmin (fx- n-pids 1) (fx- n-pids eph-tail))))
                                       (nominal?   (eq? (residency-wave-budget-pressure budget) 'nominal))
                                       (has-rec?   (and (gpu-prog-has-recurrent? mh.prog) #t))
                                       (cur-pos    (:- (gpu-prog-pos mh.prog) :fixnum))
                                       (live-ok?   (and tenant-ok? (fx> mh.live-kv-len 0) (fx= cur-pos mh.live-kv-len)))
                                       (live-lcp   (if (and live-ok? (fx> n-pids 1))
                                                     (%mg-lcp-len (reverse mh.live-kv-rev) pids (fx- n-pids 1)) 0))
                                       (exact-slot? (and tenant-ok? (fx>= mh.prefix-slot-id 0)
                                                         (fx> clen 0) (fx= clen (fx- n-pids 1))
                                                         (or exact-hit? (%mg-list-prefix? mh.prefix-pf-toks pids))))
                                       (mt-slot?    (and tenant-ok? (not exact-slot?) (fx>= mh.mt-slot-id 0)
                                                         (fx> mt-len 0) (fx< mt-len n-pids)
                                                         (%mg-list-prefix? mh.mt-pf-toks pids)))
                                       (live-exact? (and (not exact-slot?) (not mt-slot?)
                                                         live-ok? (fx> live-lcp 0) (fx= live-lcp mh.live-kv-len)))
                                       (gqa-rewind? (and (not exact-slot?) (not mt-slot?) (not live-exact?)
                                                         live-ok? (not has-rec?) (fx> live-lcp 0) (fx< live-lcp mh.live-kv-len)))
                                       (slot-pfx?   (and tenant-ok? (not exact-slot?) (not mt-slot?)
                                                         (not live-exact?) (not gqa-rewind?)
                                                         (fx>= mh.prefix-slot-id 0) (fx> clen 0) (fx< clen n-pids)
                                                         (%mg-list-prefix? mh.prefix-pf-toks pids)))
                                       (waves-box   (box 0))
                                       (snap-mt!
                                         (lambda ()
                                           (when (and nominal? (fx> new-anc 0) (fx> n-pids 1))
                                             (let* ((pool (model-session-gdn-pool mh.sess))
                                                    (old  mh.mt-slot-id) (nep (fx+ mh.mt-slot-epoch 1))
                                                    (nsid (with-catch (lambda (_e) -1)
                                                            (lambda ()
                                                              (gdn-pool-alloc-and-snapshot-async!
                                                                pool -1 nep (list-ref pids new-anc))))))
                                               (when (fx>= (:- nsid :fixnum) 0)
                                                 (when (fx>= old 0) (with-catch void (lambda () (gdn-pool-release-slot! pool old))))
                                                 (set! mh.mt-slot-id (:- nsid :fixnum)) (set! mh.mt-slot-epoch nep)
                                                 (set! mh.mt-pf-toks (%mg-list-take pids new-anc)))))))
                                       (cold-run!
                                         (lambda ()
                                           (%mg-release-prefix-slot-locked! mh #f)
                                           (%mg-continue! mh pids 0 new-anc snap-mt! waves-box)))
                                       (restore-or-cold!
                                         (lambda (pool sid sep pfx-len anc-pos allow-snap?)
                                           (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot-async! pool sid 0 sep)))
                                             (if (fx= (:- rc :fixnum) 0)
                                               (%mg-continue! mh pids pfx-len anc-pos
                                                              (and allow-snap? (fx> anc-pos pfx-len) snap-mt!) waves-box)
                                               (cold-run!)))))
                                       (res
                                        (residency-wave-guard-execute!
                                          (lambda ()
                                            (let ((pool (model-session-gdn-pool mh.sess)))
                                              (cond
                                                (exact-slot? (restore-or-cold! pool mh.prefix-slot-id mh.prefix-slot-epoch clen clen #f))
                                                (mt-slot?    (restore-or-cold! pool mh.mt-slot-id mh.mt-slot-epoch mt-len new-anc #t))
                                                ((or live-exact? gqa-rewind?)
                                                 (when gqa-rewind? (gpu-prog-set-pos! mh.prog live-lcp))
                                                 (%mg-continue! mh pids live-lcp new-anc (and (fx> new-anc live-lcp) snap-mt!) waves-box))
                                                (slot-pfx?   (restore-or-cold! pool mh.prefix-slot-id mh.prefix-slot-epoch clen new-anc #t))
                                                (else        (cold-run!)))))
                                          (lambda (_deny) (%mg-trec! 7 1) (cons -99 0))
                                          mh.fg-opt mh.track-id #f waves-box))
                                       (ntok  (:- (car res) :fixnum))
                                       (saved (:- (cdr res) :fixnum))
                                       (beg-ms (* (- (time->seconds (current-time)) t-beg0) 1000.0)))
                                  (if (fx<= ntok 0)
                                    (values #f ev-d? #f)
                                    (let* ((out-pids (model-session-last-prompt-ids mh.sess))
                                           (op-len   (if (list? out-pids) (length out-pids) 0))
                                           (ftok     (:- (model-session-next-input-tok mh.sess) :fixnum))
                                           (delta    (fxmax 0 (fx- ntok saved)))
                                           (ev2?     (%mg-drain-pending-evict-locked! mh))
                                           (any-ev?  (or ev-d? ev2?))
                                           (cap-info #f))
                                      (set! mh.prompt-toks (if (list? out-pids) out-pids '()))
                                      (set! mh.pending-tok ftok)
                                      (set! mh.step-seed 1)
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
                                      (when (and (fx= saved 0) (eq? pmode 'dram-shadow-exact))
                                        (set! mh.shadow-resumes (fx+ mh.shadow-resumes 1)))
                                      (when (and (fx= saved 0) (eq? pmode 'dram-compositional-prerope-gdn))
                                        (set! mh.compositional-resumes (fx+ mh.compositional-resumes 1)))
      (if (fx> saved 0)
        (begin
          (set! mh.prefix-hits (fx+ mh.prefix-hits 1))
          (set! mh.prefix-tokens-saved (fx+ mh.prefix-tokens-saved saved))
          (%mg-trec! 11 1) (%mg-trec! 12 saved)
          (when (fx> delta 0) (%mg-trec! 9 delta))
          ;; RT-123: Monotonically advance prompt-end + Shadow-DRAM anchor on extension!
          (when (and (not any-ev?) nominal? (list? out-pids) (fx> (fx- op-len 1) clen))
            (set! cap-info (%mg-capture-prompt-end-slot-locked! mh out-pids op-len ftok #t))))
        (begin
          (%mg-trec! 9 ntok)
          (when (and (not any-ev?) nominal? (list? out-pids) (fx> op-len 1))
            (set! cap-info (%mg-capture-prompt-end-slot-locked! mh out-pids op-len ftok #f)))))
                                      (values #t any-ev? cap-info))))))))))
            (when ev-demote? (%mg-demote-shadow-off-lock! mh))
            (when (and ok? cap-args (metal-shadow-anchor-coordinator? sc))
              (with-catch void
                (lambda ()
                  (.call sc .capture-anchor!
                         mh.session-id eff-tid eff-dt eff-ps
                         (car cap-args) (cadr cap-args) (caddr cap-args)
                         block-specs-opt 0))))
            (when ok? (epistemic-wave-governor-begin-turn! mh.wave-gov))
        (:- ok? :boolean)))))))

(def (metal-graph-span-begin-turn-wire! (h : metal-graph-span-handle) (wire : :string) (enable-thinking? : :boolean := #f)) => :boolean
  (%mg-begin-turn-wire-core! h wire enable-thinking? #f 0 #f #f #f))

(def (metal-graph-span-begin-structured-turn! (h : metal-graph-span-handle) (user-text : :string)
                                              (enable-thinking? : :boolean := #f) (block-specs-opt #f)
                                              (seam-defuse-tokens : :fixnum := 0)
                                              (tenant-id-opt #f) (domain-tag-opt #f) (policy-seal-opt #f)) => :boolean
  (%mg-begin-turn-wire-core! h (string-append "\x01;user\x02;" user-text) enable-thinking?
                             block-specs-opt seam-defuse-tokens tenant-id-opt domain-tag-opt policy-seal-opt))

(def (metal-graph-span-begin-turn! (h : metal-graph-span-handle) (user-text : :string) (enable-thinking? : :boolean := #f)) => :boolean
  (metal-graph-span-begin-turn-wire! h (string-append "\x01;user\x02;" user-text) enable-thinking?))

(def (metal-graph-span-begin-turn-messages! (h : metal-graph-span-handle) (messages : :list) (enable-thinking? : :boolean := #f)) => :boolean
  (metal-graph-span-begin-turn-wire! h
    (let lp ((xs messages) (parts '())) => :string
      (if (null? xs) (:- (apply string-append (reverse parts)) :string)
        (let ((m (car xs)))
          (lp (cdr xs) (cons (string-append "\x01;" (if (pair? m) (:- (car m) :string) "user")
                                            "\x02;" (if (pair? m) (:- (cdr m) :string) "")) parts)))))
    enable-thinking?))

;; Continuation-Native Live-Cursor Multi-Turn Append (0-reset, 0-blit, guarded `RT-120`/`RT-124`)
(def (metal-graph-span-continue-user-turn! (h : metal-graph-span-handle) (user-text : :string)
                                           (enable-thinking? : :boolean := #f)) => :boolean
  (using (mh h :- metal-graph-span-handle)
    (if (or (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0)) (fx<= mh.live-kv-len 0))
      (metal-graph-span-begin-turn! h user-text enable-thinking?)
      (begin
        (%mg-sync-breaker-hook! mh)
        (let-values (((ok? ev-demote?)
                      (with-owned-mutex-wait mh.turn-mu
                        (if (not (%mg-live-locked? mh))
                          (values #f #f)
                          (let* ((ev-d?   (%mg-drain-pending-evict-locked! mh))
                                 (budget  (residency-wave-guard-snapshot-budget #f #f #f mh.fg-opt mh.track-id))
                                 (cur-pos (:- (gpu-prog-pos mh.prog) :fixnum)))
                            (cond
                              ((not (residency-wave-budget-admit-gpu-wave? budget))
                               (%mg-trec! 7 1) (values #f ev-d?))
                              ((not (fx= cur-pos mh.live-kv-len)) (values #f ev-d?))
                              (else
                               (let* ((t0       (time->seconds (current-time)))
                                      (ctoks    (if enable-thinking? mh.close-toks-th mh.close-toks-nt))
                                      (u-enc    (model-session-encode-chat-tokens mh.sess (string-append "\x01;user\x02;" user-text) enable-thinking?))
                                      (u-delta  (if (and (fx> mh.bos-len 0) (pair? u-enc)) (cdr u-enc) u-enc))
                                      (delta    (if (and (memv mh.pending-tok mh.eos-ids) #t)
                                                  (append ctoks u-delta) (cons mh.pending-tok (append ctoks u-delta))))
                                      (dlen     (length delta)) (pf-cnt (fxmax 0 (fx- dlen 1)))
                                      (pf-delta (%mg-list-take delta pf-cnt))
                                      (last-tok (:- (list-ref delta pf-cnt) :fixnum))
                                      (wbox     (box (if (fx<= pf-cnt 0) 0 (fxquotient (fx+ pf-cnt 31) 32))))
                                      (rok?     (residency-wave-guard-execute!
                                                  (lambda () (when (fx> pf-cnt 0) (model-session-forward-hidden! mh.sess pf-delta 32)) #t)
                                                  (lambda (_d) (%mg-trec! 7 1) #f) mh.fg-opt mh.track-id #f wbox))
                                      (beg-ms   (* (- (time->seconds (current-time)) t0) 1000.0)))
                                 (if (not rok?)
                                   (values #f ev-d?)
                                   (let* ((saved mh.live-kv-len)
                                          (new-rev (let lp ((xs pf-delta) (acc mh.live-kv-rev :- :list)) => :list
                                                     (if (null? xs) acc (lp (cdr xs) (cons (car xs) acc)))))
                                          (new-len (fx+ saved pf-cnt)) (tot (fx+ new-len 1))
                                          (full-p  (append (reverse new-rev) (list last-tok))))
                                     (set! mh.live-kv-rev new-rev) (set! mh.live-kv-len new-len)
                                     (set! mh.pending-tok last-tok) (set! mh.prompt-toks full-p) (set! mh.step-seed 1)
                                     (set! mh.prefix-full-toks full-p) (set! mh.prefix-wire "")
                                     (set! mh.last-begin-ntok tot) (set! mh.last-begin-saved saved)
                                     (set! mh.last-begin-delta dlen) (set! mh.last-begin-ms beg-ms)
                                     (set! mh.prefix-hits (fx+ mh.prefix-hits 1))
                                     (set! mh.prefix-tokens-saved (fx+ mh.prefix-tokens-saved saved))
                                     (%mg-trec! 11 1) (%mg-trec! 12 saved) (when (fx> dlen 0) (%mg-trec! 9 dlen))
                                     (values #t (or ev-d? (%mg-drain-pending-evict-locked! mh)))))))))))))
          (when ev-demote? (%mg-demote-shadow-off-lock! mh))
          (when ok? (epistemic-wave-governor-begin-turn! mh.wave-gov))
          (:- ok? :boolean))))))

(def (metal-graph-span-prompt-tokens (h : metal-graph-span-handle)) => :list (metal-graph-span-handle-prompt-toks h))
(def (metal-graph-span-first-tok (h : metal-graph-span-handle)) => :fixnum (metal-graph-span-handle-pending-tok h))
(def (metal-graph-span-eos-ids (h : metal-graph-span-handle)) => :list (metal-graph-span-handle-eos-ids h))

(def (metal-graph-span-decode-piece-fn (h : metal-graph-span-handle)) => :procedure
  (using (mh h :- metal-graph-span-handle)
    (lambda (tid)
      (if (or (not (fixnum? tid)) (fx< tid 0)
              (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0)))
        ""
        ;; RT-120a: Lock `mh.turn-mu` & re-verify live session before writing shared `mh.utf8-buf`!
        (:- (with-owned-mutex-wait mh.turn-mu
              (if (not (%mg-live-locked? mh))
                ""
                (let ((plen (:- (model-session-decode-token->utf8! mh.sess tid #f mh.utf8-buf) :fixnum)))
                  (if (fx> plen 0)
                    (bytes->string (subu8vector mh.utf8-buf 0 plen))
                    ""))))
            :string)))))

;; ============================================================================
;; 2. Real Apple Silicon Metal `WaveActuatorIface` & `BatchedWaveActuatorIface`
;; ============================================================================

(def (%mg-exec-coalesced-wave! (self : metal-graph-span-handle)
                               sync-s32 sync-n draft-s32 draft-n _mcde-ok?)
  (using (mh self :- metal-graph-span-handle)
    (if (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
      (vector 0 -1 0 #f 0)
      (let-values (((ev-demote? out-vec)
                    (with-owned-mutex-wait mh.turn-mu
                      ;; RT-120a: Re-check closed & live session INSIDE `mh.turn-mu`!
                      (if (not (%mg-live-locked? mh))
                        (values #f (vector 0 -1 0 #f 0))
                            (let* ((ev-d?  (%mg-drain-pending-evict-locked! mh))
                                   (sn     (if (s32vector? sync-s32)
                                             (fxmin (fxmax 0 (:- sync-n :fixnum)) (s32vector-length (:- sync-s32 :s32vector))) 0))
                                   (dn     (if (s32vector? draft-s32)
                                             (fxmin (fxmax 0 (:- draft-n :fixnum)) (s32vector-length (:- draft-s32 :s32vector))) 0))
                                   (budget (residency-wave-guard-snapshot-budget #f (fxmax 1 dn) #f mh.fg-opt mh.track-id)))
                              (if (not (residency-wave-budget-admit-gpu-wave? budget))
                                (begin (%mg-trec! 7 1) (values ev-d? (vector 0 -1 0 #f 0)))
                                (let ((sync-ok?
                                       (if (fx<= sn 0) #t
                                         (let* ((tin (%mg-ensure-toks-in! mh (fxmax 1 sn)))
                                                (rc  (residency-wave-guard-execute!
                                                       (lambda ()
                                                         (s32vector-set! tin 0 mh.pending-tok)
                                                         (let cp ((i 0 :- :fixnum))
                                                           (when (fx< i (fx- sn 1))
                                                             (s32vector-set! tin (fx+ i 1) (s32vector-ref (:- sync-s32 :s32vector) i))
                                                             (cp (fx+ i 1))))
                                                         (gpu-prog-sync-forced-span! mh.prog mh.tenc tin sn 0))
                                                       (lambda (_deny) (%mg-trec! 7 1) -99)
                                                       mh.fg-opt mh.track-id)))
                                           (if (fx>= (:- rc :fixnum) 0)
                                             (begin
                                               (let rec ((i 0 :- :fixnum))
                                                 (when (fx< i sn)
                                                   (set! mh.live-kv-rev (cons (s32vector-ref tin i) mh.live-kv-rev))
                                                   (rec (fx+ i 1))))
                                               (set! mh.live-kv-len (fx+ mh.live-kv-len sn))
                                               (set! mh.pending-tok (s32vector-ref (:- sync-s32 :s32vector) (fx- sn 1)))
                                               (%mg-trec! 5 sn) #t)
                                             #f)))))
                                  (if (not sync-ok?)
                                    (begin (%mg-trec! 10 1) (values ev-d? (vector 0 -1 0 #f 0)))
                                ;; Step 2: Single Coalesced Metal Wave (`1 + eff-dn` tokens -> 0-ULP Exact Parity!)
                                (let* ((bk      (:- mh.backend decode-backend))
                                       (cur-p   (:- ((decode-backend-pos-fn bk)) :fixnum))
                                       (max-s   (:- ((decode-backend-max-seq-fn bk)) :fixnum))
                                       (seq-rem (fxmax 0 (fx- max-s 1 cur-p)))
                                       (mgam    (residency-wave-budget-max-gamma budget))
                                       (seed    mh.step-seed))
                                  (set! mh.step-seed (fx+ seed 1))
                                  (if (fx<= seq-rem 0)
                                    (values ev-d? (vector 0 (car mh.eos-ids) 0 #f 0))
                                    (let-values (((chosen-b cap-ep)
                                                  (epistemic-wave-governor-select-batch!
                                                    mh.wave-gov dn mgam seq-rem 32)))
                                      (let ((eff-dn (fxmax 0 (fx- chosen-b 1)))
                                            (tw0    (time->seconds (current-time))))
                                        (if (fx= eff-dn 0)
                                          (let* ((res  (residency-wave-guard-execute!
                                                         (lambda ()
                                                           (let-values (((nt nanf) ((decode-backend-step-fn bk) mh.pending-tok 0.0 seed)))
                                                             (cons nt nanf)))
                                                         (lambda (_deny) (%mg-trec! 7 1) (cons -1 1))
                                                         mh.fg-opt mh.track-id))
                                                 (nt   (:- (car res) :fixnum))
                                                 (nanf (:- (cdr res) :fixnum))
                                                 (wus  (inexact->exact (round (* (- (time->seconds (current-time)) tw0) 1000000.0)))))
                                            (if (or (fx< nt 0) (not (fx= nanf 0)))
                                              (begin (%mg-trec! 10 1) (values ev-d? (vector 0 -1 0 #f 0)))
                                              (begin
                                                (epistemic-wave-governor-observe-wave! mh.wave-gov cap-ep 1 0 wus)
                                                (set! mh.live-kv-rev (cons mh.pending-tok mh.live-kv-rev))
                                                (set! mh.live-kv-len (fx+ mh.live-kv-len 1))
                                                (set! mh.pending-tok nt)
                                                (%mg-trec! 1 1) (%mg-trec! 2 1)
                                                (values ev-d? (vector 0 nt 220 #f mh.wave-bytes)))))
                                          (let* ((batch-n chosen-b)
                                                 (tin     (%mg-ensure-toks-in! mh batch-n)))
                                            (s32vector-set! tin 0 mh.pending-tok)
                                            (let cp ((i 0 :- :fixnum))
                                              (when (fx< i eff-dn)
                                                (s32vector-set! tin (fx+ i 1) (s32vector-ref (:- draft-s32 :s32vector) i))
                                                (cp (fx+ i 1))))
                                            (let* ((res  (residency-wave-guard-execute!
                                                           (lambda ()
                                                             (let-values (((na nanf)
                                                                           ((decode-backend-verify-batch-fn bk)
                                                                            tin batch-n 0.0 seed mh.toks-out)))
                                                               (cons na nanf)))
                                                           (lambda (_deny) (%mg-trec! 7 1) (cons 0 1))
                                                           mh.fg-opt mh.track-id))
                                                   (na   (:- (car res) :fixnum))
                                                   (nanf (:- (cdr res) :fixnum))
                                                   (wus  (inexact->exact (round (* (- (time->seconds (current-time)) tw0) 1000000.0)))))
                                              (if (or (fx<= na 0) (not (fx= nanf 0)))
                                                (begin (%mg-trec! 10 1) (values ev-d? (vector 0 -1 0 #f 0)))
                                                (let* ((acc-draft (fxmax 0 (fxmin eff-dn (fx- na 1))))
                                                       (bonus-tok (s32vector-ref mh.toks-out acc-draft)))
                                                  (epistemic-wave-governor-observe-wave! mh.wave-gov cap-ep batch-n acc-draft wus)
                                                  (let rec ((i 0 :- :fixnum))
                                                    (when (fx< i na)
                                                      (set! mh.live-kv-rev (cons (s32vector-ref tin i) mh.live-kv-rev))
                                                      (rec (fx+ i 1))))
                                                  (set! mh.live-kv-len (fx+ mh.live-kv-len na))
                                                  (set! mh.pending-tok bonus-tok)
                                                  (%mg-trec! 1 1) (%mg-trec! 2 na) (%mg-trec! 3 eff-dn)
                                                  (when (fx> acc-draft 0) (%mg-trec! 4 acc-draft))
                                                  (values ev-d? (vector acc-draft bonus-tok (if (fx> acc-draft 0) 60 220) #f mh.wave-bytes)))))))))))))))))))
        (when ev-demote? (%mg-demote-shadow-off-lock! mh))
        out-vec))))

(def (%mg-exec-batched-mcone-wave! (self : metal-graph-span-handle)
                                   _hole-ids _sync-vecs _sync-lens
                                   draft-vecs draft-lens _cone-masks batch-n _mcde-flags)
  (using (mh self :- metal-graph-span-handle)
    (let ((bn (fxmax 0 (:- batch-n :fixnum))))
      (if (or (fx<= bn 0)
              (not (fx= (atomic-fxbox-ref mh.closed-b (memory-order acquire)) 0))
              (not (s32vector? draft-lens)) (not (vector? draft-vecs)))
        (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0)
        (let* ((budget (residency-wave-guard-snapshot-budget bn #f #f mh.fg-opt mh.track-id))
               (cap-h  (fxmin bn (fxmin (residency-wave-budget-max-holes budget)
                                        (fxmin (s32vector-length (:- draft-lens :s32vector))
                                               (vector-length (:- draft-vecs :vector)))))))
          (if (or (not (residency-wave-budget-admit-gpu-wave? budget)) (fx<= cap-h 0))
            (begin (%mg-trec! 7 1) (vector (make-vector bn (vector 0 -1 0 #f 1000 200 100)) 0))
            (let ((out-vec (make-vector bn (vector 0 -1 0 #f 1000 200 100))))
              (let lp ((i 0 :- :fixnum))
                (when (fx< i cap-h)
                  (let* ((dl (s32vector-ref (:- draft-lens :s32vector) i))
                         (dv (vector-ref (:- draft-vecs :vector) i))
                         (wv (%mg-exec-coalesced-wave! self '#s32() 0 (if (s32vector? dv) dv '#s32()) dl #f)))
                    (vector-set! out-vec i
                      (vector (vector-ref wv 0) (vector-ref wv 1) (vector-ref wv 2) (vector-ref wv 3) 1000 200 100)))
                  (lp (fx+ i 1))))
              (%mg-trec! 6 cap-h) (vector out-vec mh.wave-bytes))))))))

(implement WaveActuatorIface metal-graph-span-handle (exec-coalesced-wave! %mg-exec-coalesced-wave!))
(implement BatchedWaveActuatorIface metal-graph-span-handle (exec-batched-mcone-wave! %mg-exec-batched-mcone-wave!))
(def (metal-graph-span-wave-actuator (h : metal-graph-span-handle)) (WaveActuatorIface h))
(def (metal-graph-span-batched-actuator (h : metal-graph-span-handle)) (BatchedWaveActuatorIface h))

(def (%run-mg-seq-loop! (h : metal-graph-span-handle) (max-tokens : :fixnum) (t0 : :flonum))
  (using (mh h :- metal-graph-span-handle)
    (let* ((bk (:- mh.backend decode-backend)) (step-fn (decode-backend-step-fn bk))
           (dec-fn (metal-graph-span-decode-piece-fn h)) (eoss mh.eos-ids) (t-dec0 (time->seconds (current-time))))
      (let lp ((step 0 :- :fixnum) (in-tok mh.pending-tok :- :fixnum) (ids-rev '()) (parts-rev '()))
        (if (fx>= step max-tokens)
          (values (apply string-append (reverse parts-rev)) (reverse ids-rev) step
                  (* (- (time->seconds (current-time)) t-dec0) 1000.0) (* (- (time->seconds (current-time)) t0) 1000.0))
          (let* ((step-res
                  (with-owned-mutex-wait mh.turn-mu
                    (if (not (%mg-live-locked? mh)) (cons -1 1)
                      (let ((r (residency-wave-guard-execute!
                                 (lambda () (let-values (((nt nanf) (step-fn in-tok 0.0 (fx+ 1 step)))) (cons nt nanf)))
                                 (lambda (_deny) (cons -1 1)) mh.fg-opt mh.track-id)))
                        (when (and (fx>= (:- (car r) :fixnum) 0) (fx= (:- (cdr r) :fixnum) 0))
                          (set! mh.live-kv-rev (cons in-tok mh.live-kv-rev))
                          (set! mh.live-kv-len (fx+ mh.live-kv-len 1)))
                        r))))
                 (nt (:- (car step-res) :fixnum)) (nanf (:- (cdr step-res) :fixnum)))
            (if (or (fx< nt 0) (not (fx= nanf 0)) (and (memv nt eoss) #t))
              (values (apply string-append (reverse parts-rev)) (reverse ids-rev) (fx+ step 1)
                      (* (- (time->seconds (current-time)) t-dec0) 1000.0) (* (- (time->seconds (current-time)) t0) 1000.0))
              (lp (fx+ step 1) nt (cons nt ids-rev) (cons (dec-fn nt) parts-rev)))))))))

(def (run-metal-graph-sequential-baseline-encoded! (h : metal-graph-span-handle) (pids : :list) (max-tokens : :fixnum))
  (let ((t0 (time->seconds (current-time))))
    (using (mh h :- metal-graph-span-handle)
      (with-owned-mutex-wait mh.turn-mu
        (unless (%mg-live-locked? mh) (error "run-metal-graph-sequential-baseline-encoded!: handle closed"))
        (%mg-release-prefix-slot-locked! mh #t)
        (let ((nt (:- (model-session-begin-chat-with-encoded-tokens! mh.sess pids) :fixnum)))
          (when (fx<= nt 0) (error "run-metal-graph-sequential-baseline-encoded!: prefill failed"))
          (set! mh.pending-tok (:- (model-session-next-input-tok mh.sess) :fixnum))
          (set! mh.live-kv-rev (%mg-list-take-rev pids (fx- (length pids) 1)))
          (set! mh.live-kv-len (fx- (length pids) 1)))))
    (%run-mg-seq-loop! h max-tokens t0)))

(def (run-metal-graph-sequential-baseline-wire! (h : metal-graph-span-handle) (turns-wire : :string)
                                                (max-tokens : :fixnum) (enable-thinking? : :boolean := #f))
  (let ((t0 (time->seconds (current-time))))
    (unless (metal-graph-span-begin-turn-wire! h turns-wire enable-thinking?)
      (error "run-metal-graph-sequential-baseline-wire!: begin-turn failed"))
    (%run-mg-seq-loop! h max-tokens t0)))

(def (run-metal-graph-sequential-baseline! (h : metal-graph-span-handle) (user-text : :string)
                                           (max-tokens : :fixnum) (enable-thinking? : :boolean := #f))
  (run-metal-graph-sequential-baseline-wire! h (string-append "\x01;user\x02;" user-text) max-tokens enable-thinking?))
