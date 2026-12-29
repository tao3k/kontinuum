;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live GPU Decode Wave Bridge for Relocatable `EpistemicTraceJit.` with
;;; POO/CLOS-MOP Hierarchical Cascade (`W_hi=6 -> W_lo=4`) & Law 38 (`HC-1b`)
;;; Context-Scoped Holographic Turn Trajectories (`trace-jit-wave-coupling.ss`).
;;; Pure Gerbil Scheme + POO/CLOS-MOP: ZERO C/FFI, ZERO `server/`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        (only-in :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo
                 KernelHardwareEnvelope.)
        "canonical-quotient-verifier.ss"
        :tao3k/kontinuum/runtime/wavefront/device-program
        "epistemic-trace-jit.ss"
        "cjk-trace-jit-tier.ss"
        "holographic-scoped-trace-cache.ss")

(export
  +trace-jit-bridge-ring-cap+
  (struct-out trace-jit-wave-bridge)
  TraceJitCascadePolicy.
  trace-jit-maxwell-admit-lo?          trace-jit-maxwell-admit-lo?$clos-generic
  trace-jit-select-cascade-proposal    trace-jit-select-cascade-proposal$clos-generic
  trace-jit-canonical-mode?            trace-jit-canonical-mode?$clos-generic
  trace-jit-normalize-token            trace-jit-normalize-token$clos-generic
  trace-jit-model-fingerprint-from-graph
  trace-jit-linear-wave-cap
  trace-jit-tile-aligned-wave-width
  trace-jit-tile-aligned-span-len
  create-trace-jit-wave-bridge
  trace-jit-bridge-set-quotient!
  trace-jit-bridge-set-eos-ids!
  trace-jit-bridge-set-cjk-flags-fn!
  trace-jit-bridge-set-context-scope!
  trace-jit-bridge-effective-wave-cap
  trace-jit-bridge-tier-window
  trace-jit-bridge-reset-context!
  trace-jit-bridge-seed-tokens!
  trace-jit-bridge-peek-chain!
  trace-jit-bridge-record-hit!
  trace-jit-bridge-stage-proposal!
  trace-jit-bridge-propose-chain!
  trace-jit-bridge-observe-committed!
  trace-jit-bridge-trim-ring!
  trace-jit-bridge-flush-tail!
  trace-jit-bridge-export-gossip-frames
  trace-jit-bridge-admit-gossip-frame!
  trace-jit-bridge-admit-gossip-batch!
  trace-jit-bridge-stats
  TraceJitWaveBridge.)

(def +trace-jit-bridge-ring-cap+ 128)
(def +bridge-fnv-offset+ 1469598103934665603)
(def +bridge-fnv-mul+    1099511628211)

(def (%fnv63-mix (h : :integer) (v : :integer)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and v #xFFFFFFFF)) +bridge-fnv-mul+)
               #x7FFFFFFFFFFFFFFF))

;; Deterministically derive a 63-bit structural model fingerprint from a live
;; `gpu-program` (op count, vocab size, recurrent/MoE/PLE flags, and first 24 op
;; metadata headers). Zero hardcoded model names or host paths!
(def (trace-jit-model-fingerprint-from-graph prog) => :integer
  (if (not prog)
    #x4B4F4E5430303031
    (let* ((nops (gpu-prog-op-count prog))
           (voc  (gpu-prog-vocab-size prog))
           (rec  (if (gpu-prog-has-recurrent? prog) 1 0))
           (moe  (if (gpu-program-has-moe? prog) 1 0))
           (ple  (if (gpu-prog-has-ple? prog) 1 0))
           (h0   (%fnv63-mix
                   (%fnv63-mix
                     (%fnv63-mix
                       (%fnv63-mix (%fnv63-mix +bridge-fnv-offset+ nops) voc)
                       rec)
                     moe)
                   ple))
           (lim  (fxmin 24 nops))
           (meta (make-u32vector 40 0)))
      (let lp ((i 0 :- :fixnum) (h h0 :- :integer)) => :integer
        (if (fx>= i lim)
          h
          (begin
            (gpu-prog-read-op prog i meta)
            (let lp2 ((j 0 :- :fixnum) (hj h :- :integer)) => :integer
              (if (fx>= j 8)
                (lp (fx+ i 1) hj)
                (lp2 (fx+ j 1) (%fnv63-mix hj (u32vector-ref meta j)))))))))))

;; Exact Lean-proved hardware wave-cap for a promoted linear macro-draft chain:
;;   - MoE cold: `<= 8`; MoE hot: `<= 16`
;;   - GDN recurrent linear chain (`save-rec = 1`, zero replay on full accept): `<= 16`
;;   - Pure-attention dense AMX: `<= 32`
(def (trace-jit-linear-wave-cap (has-rec? : :boolean)
                                (has-moe? : :boolean)
                                (hot? : :boolean)
                                (room : :fixnum)) => :fixnum
  (let ((hw (cond
              (has-moe? (if hot? 16 8))
              (has-rec? 16)
              (else 32))))
    (fxmax 1 (fxmin hw room))))

;; AMX / Simdgroup `8x8` tile-aligned Trace-JIT wave width `B*`
;; (`TileAlignedTraceJitWarmupSafety.lean` Theorems 2 & 3):
;;   - Cold MoE: `8` (`mg_qmm_q4gpu_m8`, zero Coupon-Collector blowup)
;;   - Dense / GDN / Hot MoE: `16` (`mg_qmm_q4gpu_m16`, zero dark-row waste)
(def (trace-jit-tile-aligned-wave-width (has-rec? : :boolean)
                                        (has-moe? : :boolean)
                                        (hot? : :boolean := #f)) => :fixnum
  (cond
    (has-moe? (if hot? 16 8))
    (has-rec? 16)
    (else 16)))

;; Hardware-derived tile-aligned cartridge span length `L* = B* - 1`:
;; `15` for dense/GDN (`1 + 15 = B = 16`), `7` for cold MoE (`1 + 7 = B = 8`).
(def (trace-jit-tile-aligned-span-len (has-rec? : :boolean)
                                      (has-moe? : :boolean)
                                      (hot? : :boolean := #f)) => :fixnum
  (fx- (trace-jit-tile-aligned-wave-width has-rec? has-moe? hot?) 1))

;; ============================================================================
;; Open POO + CLOS-MOP Hierarchical Cascade Policy (`Lean Theorem 45`)
;; ============================================================================

(.def (TraceJitCascadePolicy. self [AlgorithmEngineBase. ReactiveConfigLensMixin.])
  feature-name:           'decode-trace-jit-hierarchical-cascade-policy
  implementation-name:    'longest-anchor-maxwell-gated-w6-w4-cascade
  zero-ulp-exact?:        #t
  hi-anchor-window:       6
  lo-anchor-window:       4
  lo-warmup-waves:        4
  min-lo-accept-per-wave: 1.5
  moe-allow-cold-lo4?:    #f)

(.defgeneric trace-jit-maxwell-admit-lo? (policy lo-waves-exec lo-draft-acc has-moe? hot?))
(.defgeneric trace-jit-select-cascade-proposal (policy hi-draft lo-draft maxwell-allow-lo?))
(.defgeneric trace-jit-canonical-mode? (policy quotient-opt))
(.defgeneric trace-jit-normalize-token (policy quotient-opt tok))

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (e (prototype TraceJitCascadePolicy.)))
      (qualifier policy-append)
      '(non-prefix-relocatable-w6-w4-cascade
        maxwell-demon-lo4-gate
        quotient-normalized-anchor-cascade
        mode-isolated-byzantine-gossip))

    (.defmethod (trace-jit-canonical-mode? (p (prototype TraceJitCascadePolicy.)) quotient-opt)
      (and (canonical-quotient-session? quotient-opt)
           (quotient-session-active? (:- quotient-opt canonical-quotient-session))))

    (.defmethod (trace-jit-normalize-token (p (prototype TraceJitCascadePolicy.)) quotient-opt tok)
      (let ((t (fxmax 0 (:- tok :fixnum))))
        (if (and (canonical-quotient-session? quotient-opt)
                 (quotient-session-active? (:- quotient-opt canonical-quotient-session)))
          (quotient-normalize-token (:- quotient-opt canonical-quotient-session) t)
          t)))

    (.defmethod (trace-jit-maxwell-admit-lo? (p (prototype TraceJitCascadePolicy.))
                                             lo-waves-exec lo-draft-acc has-moe? hot?)
      (if (and has-moe? (not hot?) (not (.@ p moe-allow-cold-lo4?)))
        #f
        (let ((warm (:- (.@ p lo-warmup-waves) :fixnum))
              (min-a (:- (.@ p min-lo-accept-per-wave) :flonum)))
          (or (fx< (:- lo-waves-exec :fixnum) warm)
              (fl>= (fl/ (exact->inexact (:- lo-draft-acc :fixnum))
                         (exact->inexact (fxmax 1 (:- lo-waves-exec :fixnum))))
                    min-a)))))
    (.defmethod (trace-jit-select-cascade-proposal (p (prototype TraceJitCascadePolicy.))
                                                   hi-draft lo-draft maxwell-allow-lo?)
      (cond
        ((u32vector? hi-draft) (values hi-draft 'hi6))
        ((and maxwell-allow-lo? (u32vector? lo-draft)) (values lo-draft 'lo4))
        (else (values #f 'miss))))))

(defstruct trace-jit-wave-bridge
  ((jit                    : epistemic-trace-jit)
   (jit-lo                 : :t)
   (q-jit                  : :t)
   (q-jit-lo               : :t)
   (quotient-opt           : :t)
   (cascade-policy         : :t)
   (fast-default-policy?   : :boolean)
   (canonical-active?      : :boolean)
   (canon-table-opt        : :t)
   (lo-warmup-cached       : :fixnum)
   (min-lo-acc-cached      : :flonum)
   (moe-cold-lo4-cached?   : :boolean)
   (promote-hits           : :fixnum)
   (max-entries            : :fixnum)
   (anchor-window          : :fixnum)
   (lo-window              : :fixnum)
   (learn-span-len         : :fixnum)
   (learn-stride           : :fixnum)
   (auto-learn?            : :boolean)
   (session-seq            : :fixnum)
   (ring                   : :s32vector)
   (ring-len               : :fixnum)
   (gen-in-turn            : :fixnum)
   (last-canonical?        : :boolean)
   (last-hit-tier          : :symbol)  ;; 'miss | 'hi6 | 'lo4
   (eos-ids                : :list)    ;; EOS token IDs capping post-EOS harvest (`[RED-NEG 63]`)
   (anchor-scratch         : :u32vector)
   (lo-scratch             : :u32vector)
   (span-scratch           : :u32vector)
   ;; Live GPU wave telemetry
   (live-proposals         : :fixnum)
   (live-hits              : :fixnum)
   (live-waves-exec        : :fixnum)
   (live-draft-acc         : :fixnum)
   (lo-hits                : :fixnum)
   (lo-waves-exec          : :fixnum)
   (lo-draft-acc           : :fixnum)
   (quotient-hits          : :fixnum)
   (quotient-spans-harvest : :fixnum)
   (spans-harvested        : :fixnum)
   (spans-promoted         : :fixnum)
   (scoped-store           : hc-scoped-trace-store)
   (cjk-tier               : cjk-trace-jit-tier))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#trace-jit-wave-bridge)

(def (%bridge-ensure-quotient-tables! (b : trace-jit-wave-bridge)) => :void
  (unless (epistemic-trace-jit? b.q-jit)
    (let ((mfp (epistemic-trace-jit-model-fingerprint b.jit)))
      (set! b.q-jit
            (create-epistemic-trace-jit
              model-fingerprint: mfp
              anchor-window:     b.anchor-window
              promote-hits:      b.promote-hits
              max-entries:       b.max-entries))
      (when (fx> b.lo-window 0)
        (set! b.q-jit-lo
              (create-epistemic-trace-jit
                model-fingerprint: mfp
                anchor-window:     b.lo-window
                promote-hits:      b.promote-hits
                max-entries:       b.max-entries)))))
  (void))

(def (%bridge-active-tiers (b : trace-jit-wave-bridge))
  (if b.canonical-active?
    (values #t (:- b.q-jit epistemic-trace-jit) b.q-jit-lo)
    (values #f b.jit b.jit-lo)))

(def (%bridge-norm-tok (b : trace-jit-wave-bridge) (tok : :fixnum)) => :fixnum
  (if b.fast-default-policy?
    (let ((t (fxmax 0 tok))
          (tbl b.canon-table-opt))
      (if (s32vector? tbl)
        (let ((v (:- tbl :s32vector)))
          (if (fx< t (s32vector-length v)) (s32vector-ref v t) t))
        t))
    (trace-jit-normalize-token b.cascade-policy (and b.canonical-active? b.quotient-opt) tok)))

(def (%bridge-admit-lo? (b : trace-jit-wave-bridge) (has-moe? : :boolean) (hot? : :boolean)) => :boolean
  (if b.fast-default-policy?
    (if (and has-moe? (not hot?) (not b.moe-cold-lo4-cached?))
      #f
      (or (fx< b.lo-waves-exec b.lo-warmup-cached)
          (fl>= (fl/ (exact->inexact b.lo-draft-acc)
                     (exact->inexact (fxmax 1 b.lo-waves-exec)))
                b.min-lo-acc-cached)))
    (and (trace-jit-maxwell-admit-lo?
           b.cascade-policy b.lo-waves-exec b.lo-draft-acc has-moe? hot?)
         #t)))

(def (%bridge-select-proposal (b : trace-jit-wave-bridge) hi-d lo-d allow-lo?)
  (if b.fast-default-policy?
    (cond
      ((u32vector? hi-d) (values hi-d 'hi6))
      ((and allow-lo? (u32vector? lo-d)) (values lo-d 'lo4))
      (else (values #f 'miss)))
    (trace-jit-select-cascade-proposal b.cascade-policy hi-d lo-d allow-lo?)))

(def (create-trace-jit-wave-bridge
       prog-opt:          (prog-opt #f)
       model-fingerprint: (model-fingerprint #f)
       anchor-window:     (anchor-window : :fixnum := 6)
       lo-anchor-window:  (lo-anchor-window : :fixnum := 4)
       cascade-policy:    (cascade-policy TraceJitCascadePolicy.)
       promote-hits:      (promote-hits : :fixnum := 2)
       max-entries:       (max-entries : :fixnum := 512)
       learn-span-len:    (learn-span-len 'auto)
       learn-stride:      (learn-stride : :fixnum := 1)
       auto-learn?:       (auto-learn? : :boolean := #t)
       jit-opt:           (jit-opt #f)
       quotient-opt:      (quotient-opt #f))
  => trace-jit-wave-bridge
  (let* ((aw       (fxmax 2 (fxmin 16 anchor-window)))
         (raw-slen (if (fixnum? learn-span-len)
                     (:- learn-span-len :fixnum)
                     (if prog-opt
                       (trace-jit-tile-aligned-span-len
                         (gpu-prog-has-recurrent? prog-opt)
                         (gpu-program-has-moe? prog-opt)
                         #t)
                       15)))
         (slen     (fxmax 4 (fxmin 48 raw-slen)))
         (strd     (fxmax 1 learn-stride))
         (mfp  (cond
                 ((integer? model-fingerprint) model-fingerprint)
                 ((epistemic-trace-jit? jit-opt)
                  (epistemic-trace-jit-model-fingerprint (:- jit-opt epistemic-trace-jit)))
                 (else (trace-jit-model-fingerprint-from-graph prog-opt))))
         (jit  (if (epistemic-trace-jit? jit-opt)
                 (:- jit-opt epistemic-trace-jit)
                 (create-epistemic-trace-jit
                   model-fingerprint: mfp
                   anchor-window:     aw
                   promote-hits:      promote-hits
                   max-entries:       max-entries)))
         (hi-w (epistemic-trace-jit-anchor-window jit))
         (lo-w (if (and (fx>= lo-anchor-window 4) (fx< lo-anchor-window hi-w))
                 lo-anchor-window 0))
         (jlo  (and (fx> lo-w 0)
                    (create-epistemic-trace-jit
                      model-fingerprint: mfp
                      anchor-window:     lo-w
                      promote-hits:      promote-hits
                      max-entries:       max-entries)))
         (fast? (eq? cascade-policy TraceJitCascadePolicy.))
         (q-on? (and (trace-jit-canonical-mode? cascade-policy quotient-opt) #t))
         (ctbl  (and q-on? (canonical-quotient-session? quotient-opt)
                     (canonical-quotient-session-canon-table (:- quotient-opt canonical-quotient-session))))
         (lwarm (:- (.@ cascade-policy lo-warmup-waves) :fixnum))
         (lmina (:- (.@ cascade-policy min-lo-accept-per-wave) :flonum))
         (mcld? (and (.@ cascade-policy moe-allow-cold-lo4?) #t))
         (b    (make-trace-jit-wave-bridge
                 jit jlo #f #f (and q-on? quotient-opt) cascade-policy
                 fast? q-on? ctbl lwarm lmina mcld?
                 promote-hits max-entries hi-w lo-w slen strd auto-learn? 1
                 (make-s32vector +trace-jit-bridge-ring-cap+ -1) 0 0 q-on? 'miss '()
                 (make-u32vector hi-w 0)
                 (make-u32vector (fxmax 1 lo-w) 0)
                 (make-u32vector slen 0)
                 0 0 0 0 0 0 0 0 0 0 0
                 (hc-scoped-trace-store-create)
                 (cjk-trace-jit-tier-create mfp))))
    (when q-on? (%bridge-ensure-quotient-tables! b))
    b))

;; Attach or detach an opt-in `canonical-quotient-session` cleanly, isolating
;; `strict-bit-zero-ulp` and `canonical-quotient-zero-ulp` tables (`Lean Thm 48`).
(def (trace-jit-bridge-set-quotient! (bridge : trace-jit-wave-bridge) quotient-opt) => :void
  (using (b bridge :- trace-jit-wave-bridge)
    (trace-jit-bridge-flush-tail! b)
    (let* ((q-on? (and (trace-jit-canonical-mode? b.cascade-policy quotient-opt) #t))
           (ctbl  (and q-on? (canonical-quotient-session? quotient-opt)
                       (canonical-quotient-session-canon-table (:- quotient-opt canonical-quotient-session)))))
      (set! b.quotient-opt (and q-on? quotient-opt))
      (set! b.canonical-active? q-on?)
      (set! b.canon-table-opt ctbl)
      (set! b.last-canonical? q-on?)
      (set! b.last-hit-tier 'miss)
      (when q-on? (%bridge-ensure-quotient-tables! b))))
  (void))

(def (%bridge-push-tok! (b : trace-jit-wave-bridge) (tok : :fixnum)) => :void
  (let ((ring b.ring)
        (len  b.ring-len))
    (if (fx< len +trace-jit-bridge-ring-cap+)
      (begin
        (s32vector-set! ring len tok)
        (set! b.ring-len (fx+ len 1)))
      (begin
        (do ((i 0 (fx+ i 1))) ((fx>= i (fx- +trace-jit-bridge-ring-cap+ 1)))
          (s32vector-set! ring i (s32vector-ref ring (fx+ i 1))))
        (s32vector-set! ring (fx- +trace-jit-bridge-ring-cap+ 1) tok))))
  (void))

(def (%bridge-ensure-tail-tok! (b : trace-jit-wave-bridge) (tok : :fixnum)) => :void
  (when (or (fx= b.ring-len 0)
            (not (fx= (s32vector-ref b.ring (fx- b.ring-len 1)) tok)))
    (%bridge-push-tok! b tok))
  (void))

(def (%harvest-into-tier! (b : trace-jit-wave-bridge) (jit : epistemic-trace-jit)
                          (w : :fixnum) (scratch : :u32vector)
                          (span : :u32vector) (tlen : :fixnum) (canonical? : :boolean)) => :void
  (when (and (fx> w 0) (fx>= b.ring-len (fx+ w tlen)))
    (let ((a0 (fx- b.ring-len (fx+ w tlen))))
      (do ((j 0 (fx+ j 1))) ((fx>= j w))
        (u32vector-set! scratch j (%bridge-norm-tok b (s32vector-ref b.ring (fx+ a0 j)))))
      (let ((st (trace-jit-record-verified-span!
                  jit scratch span canonical?: canonical? session-id: b.session-seq)))
        (set! b.spans-harvested (fx+ b.spans-harvested 1))
        (when canonical?
          (set! b.quotient-spans-harvest (fx+ b.quotient-spans-harvest 1)))
        (when (eq? st 'promoted)
          (set! b.spans-promoted (fx+ b.spans-promoted 1))))))
  (void))

(def (trace-jit-bridge-set-eos-ids! (bridge : trace-jit-wave-bridge) (eos-ids : :list)) => :void
  (using (b bridge :- trace-jit-wave-bridge) (set! b.eos-ids eos-ids)) (void))

;; `SB-37`: Attach model-agnostic `Std.Cjk` token-flag classifier for CJK `W_cjk = 2` Trace-JIT.
(def (trace-jit-bridge-set-cjk-flags-fn! (bridge : trace-jit-wave-bridge) flags-fn) => :void
  (cjk-trace-jit-tier-set-flags-fn! (trace-jit-wave-bridge-cjk-tier bridge) flags-fn))

;; Law 38 (`HC-1b`): Bind structural `(corpus-epoch, cut-digest, query-digest)` scope!
(def (trace-jit-bridge-set-context-scope!
       (bridge : trace-jit-wave-bridge)
       (corpus-epoch : :fixnum) (cut-digest : :integer) (query-digest : :integer)) => :integer
  (hc-scoped-trace-store-set-scope!
    (trace-jit-wave-bridge-scoped-store bridge) corpus-epoch cut-digest query-digest))

;; Law 38 (`HC-1b`): Effective verified wave cap (unlocks `W = 16` on `'scoped-w16` or `hot?`!).
(def (trace-jit-bridge-effective-wave-cap
       bridge-opt (has-rec? : :boolean) (has-moe? : :boolean) (hot? : :boolean) (room : :fixnum)) => :fixnum
  (let ((scoped? (and (trace-jit-wave-bridge? bridge-opt)
                      (eq? (trace-jit-wave-bridge-last-hit-tier (:- bridge-opt trace-jit-wave-bridge))
                           'scoped-w16))))
    (hc-moe-wave-cap has-moe? (or hot? scoped?) room)))

(def (trace-jit-bridge-tier-window (bridge : trace-jit-wave-bridge) (tier : :symbol)) => :fixnum
  (using (b bridge :- trace-jit-wave-bridge)
    (cond
      ((or (eq? tier 'hi6) (eq? tier 'scoped-w16)) b.anchor-window)
      ((eq? tier 'lo4) b.lo-window)
      ((eq? tier 'cjk2) +cjk-jit-anchor-window+)
      (else 0))))

(def (trace-jit-bridge-trim-ring! (bridge : trace-jit-wave-bridge) (n-extra : :fixnum)) => :void
  (using (b bridge :- trace-jit-wave-bridge)
    (when (fx> n-extra 0)
      (set! b.ring-len (fxmax 0 (fx- b.ring-len n-extra)))
      (set! b.gen-in-turn (fxmax 0 (fx- b.gen-in-turn n-extra)))))
  (void))

(def (trace-jit-bridge-flush-tail! (bridge : trace-jit-wave-bridge)) => :fixnum
  (using (b bridge :- trace-jit-wave-bridge)
    (hc-scoped-trace-store-commit-turn! b.scoped-store)
    (if (or (not b.auto-learn?) (fx< b.gen-in-turn 4))
      0
      (let-values (((q-on? hi-jit lo-jit) (%bridge-active-tiers b)))
        (let* ((aw    b.anchor-window)
               (lo-w  b.lo-window)
               (min-w (if (fx> lo-w 0) (fxmin aw lo-w) aw))
               (max-t (fxmin (fx- b.learn-span-len 1)
                             (fxmin b.gen-in-turn (fx- b.ring-len min-w))))
               (cnt   0))
          (do ((tlen max-t (fx- tlen 1))) ((fx< tlen 4) cnt)
            (let ((s0  (fx- b.ring-len tlen))
                  (spn (make-u32vector tlen 0)))
              (do ((j 0 (fx+ j 1))) ((fx>= j tlen))
                (u32vector-set! spn j (%bridge-norm-tok b (s32vector-ref b.ring (fx+ s0 j)))))
              (%harvest-into-tier! b hi-jit aw b.anchor-scratch spn tlen q-on?)
              (when (epistemic-trace-jit? lo-jit)
                (%harvest-into-tier! b (:- lo-jit epistemic-trace-jit)
                                     lo-w b.lo-scratch spn tlen q-on?))
              (set! cnt (fx+ cnt 1)))))))))

(def (trace-jit-bridge-reset-context! (bridge : trace-jit-wave-bridge)) => :void
  (using (b bridge :- trace-jit-wave-bridge)
    (trace-jit-bridge-flush-tail! b)
    (set! b.ring-len 0)
    (set! b.gen-in-turn 0)
    (set! b.last-hit-tier 'miss)
    (set! b.session-seq (fx+ b.session-seq 1)))
  (void))

;; Prime the rolling local anchor ring from prompt tokens.
(def (trace-jit-bridge-seed-tokens! (bridge : trace-jit-wave-bridge) toks
                                    (reset-ring? : :boolean := #t)) => :fixnum
  (using (b bridge :- trace-jit-wave-bridge)
    (when reset-ring?
      (trace-jit-bridge-flush-tail! b)
      (hc-scoped-trace-store-begin-turn! b.scoped-store)
      (set! b.ring-len 0)
      (set! b.gen-in-turn 0))
    (let* ((s32 (cond
                  ((s32vector? toks) toks)
                  ((u32vector? toks)
                   (let* ((n (u32vector-length toks)) (v (make-s32vector n 0)))
                     (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
                       (s32vector-set! v i (u32vector-ref toks i)))))
                  ((vector? toks)
                   (let* ((n (vector-length toks)) (v (make-s32vector n 0)))
                     (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
                       (s32vector-set! v i (:- (vector-ref toks i) :fixnum)))))
                  ((list? toks)
                   (let* ((n (length toks)) (v (make-s32vector n 0)))
                     (let lp ((xs toks) (i 0))
                       (if (null? xs) v
                         (begin (s32vector-set! v i (:- (car xs) :fixnum))
                                (lp (cdr xs) (fx+ i 1)))))))
                  (else '#s32())))
           (n    (s32vector-length s32)) (keep (fxmin +trace-jit-bridge-ring-cap+ n)) (off (fx- n keep)))
      (do ((i 0 (fx+ i 1))) ((fx>= i keep)) (%bridge-push-tok! b (s32vector-ref s32 (fx+ off i))))
      (when (and b.auto-learn? (fx> n 0)) (cjk-trace-jit-tier-seed-prompt! b.cjk-tier s32 b.session-seq))
      keep)))

;; Query the relocatable L2 Trace-JIT cascade (`W_hi = 6` -> Maxwell-gated `W_lo = 4`,
;; `Lean Theorems 45 & 48`) WITHOUT mutating caller wave buffers or hit counters.
;; Under opt-in `canonical-quotient-zero-ulp`, normalizes anchor windows via `N(t)`
;; (`%bridge-norm-tok`, ~2 ns direct path) for strictly monotone hit dominance over raw hashing.
;; Returns `(values wave-len draft-u32-or-#f tier max-len)` so `DraftFederationArbiter.`
;; can arbitrate against `SuffixTreeDrafter` before staging (`FourDimFederationAndComposedPvmClosure.lean`).
(def (trace-jit-bridge-peek-chain! (bridge : trace-jit-wave-bridge)
                                   (cur-tok : :fixnum)
                                   (room : :fixnum)
                                   (has-rec? : :boolean)
                                   (has-moe? : :boolean)
                                   (hot? : :boolean := #f)
                                   (buf-cap : :fixnum := 64))
  (using (b bridge :- trace-jit-wave-bridge)
    (%bridge-ensure-tail-tok! b cur-tok)
    ;; Law 38 (`HC-1b`): Context-scoped Turn-0/turn trajectory check FIRST (zero boilerplate collision, W=16!).
    (let* ((sc-cap (fx- (fxmin (hc-moe-wave-cap has-moe? #t room) buf-cap) 1))
           (sc-d   (hc-scoped-trace-store-peek b.scoped-store b.gen-in-turn sc-cap)))
      (if (u32vector? sc-d)
        (let ((dn (u32vector-length (:- sc-d :u32vector))))
          (set! b.live-proposals (fx+ b.live-proposals 1))
          (values (fx+ 1 dn) sc-d 'scoped-w16 dn))
        (let-values (((_q-on? hi-jit lo-jit) (%bridge-active-tiers b)))
          (let* ((aw      b.anchor-window)
                 (lo-w    b.lo-window)
                 (hi-cnt  (hash-length (epistemic-trace-jit-active hi-jit)))
                 (lo-cnt  (if (epistemic-trace-jit? lo-jit)
                            (hash-length (epistemic-trace-jit-active (:- lo-jit epistemic-trace-jit)))
                            0))
                 (cap     (fxmin (trace-jit-linear-wave-cap has-rec? has-moe? hot? room) buf-cap))
                 (max-len (fx- cap 1)))
            (let-values (((draft tier)
                          (if (or (fx<= max-len 0)
                                  (and (fx= hi-cnt 0) (fx= lo-cnt 0))
                                  (and (fx< b.ring-len aw) (or (fx<= lo-w 0) (fx< b.ring-len lo-w))))
                            (values #f 'miss)
                            (let* ((_p   (set! b.live-proposals (fx+ b.live-proposals 1)))
                                   (hi-d (if (and (fx> hi-cnt 0) (fx>= b.ring-len aw))
                                           (let ((st (fx- b.ring-len aw)) (anc b.anchor-scratch))
                                             (do ((i 0 (fx+ i 1))) ((fx>= i aw))
                                               (u32vector-set! anc i (%bridge-norm-tok b (s32vector-ref b.ring (fx+ st i)))))
                                             (trace-jit-propose-macro-draft hi-jit anc max-len: max-len))
                                           #f))
                                   (allow-lo? (and (not hi-d) (fx> lo-cnt 0) (epistemic-trace-jit? lo-jit)
                                                   (fx> lo-w 0) (fx>= b.ring-len lo-w) (%bridge-admit-lo? b has-moe? hot?)))
                                   (lo-d (if allow-lo?
                                           (let ((st (fx- b.ring-len lo-w)) (anc b.lo-scratch))
                                             (do ((i 0 (fx+ i 1))) ((fx>= i lo-w))
                                               (u32vector-set! anc i (%bridge-norm-tok b (s32vector-ref b.ring (fx+ st i)))))
                                             (trace-jit-propose-macro-draft (:- lo-jit epistemic-trace-jit) anc max-len: max-len))
                                           #f)))
                              (%bridge-select-proposal b hi-d lo-d allow-lo?)))))
              (if (u32vector? draft)
                (let ((dn (fxmin max-len (u32vector-length (:- draft :u32vector)))))
                  (if (fx<= dn 0) (values 1 #f 'miss max-len) (values (fx+ 1 dn) draft tier max-len)))
                ;; `SB-37`: CJK-Native `W_cjk = 2` Ideograph-Gated Trace-JIT fallback (`B <= 4` cold MoE).
                (let-values (((cd cmax) (cjk-trace-jit-tier-peek b.cjk-tier b.ring b.ring-len has-moe? hot? room buf-cap)))
                  (if (u32vector? cd)
                    (let ((dn (fxmin cmax (u32vector-length (:- cd :u32vector)))))
                      (if (fx<= dn 0)
                        (values 1 #f 'miss cmax)
                        (begin (set! b.live-proposals (fx+ b.live-proposals 1)) (values (fx+ 1 dn) cd 'cjk2 cmax))))
                    (values 1 #f 'miss max-len)))))))))))

;; Record a committed Trace-JIT proposal hit for callers that graft `peek-chain!`
;; results directly into a multi-branch tree or linear draft chain.
(def (trace-jit-bridge-record-hit! (bridge : trace-jit-wave-bridge) (tier : :symbol)) => :void
  (using (b bridge :- trace-jit-wave-bridge)
    (set! b.last-hit-tier tier)
    (set! b.live-hits (fx+ b.live-hits 1))
    (when b.canonical-active? (set! b.quotient-hits (fx+ b.quotient-hits 1)))
    (when (eq? tier 'lo4) (set! b.lo-hits (fx+ b.lo-hits 1)))
    (when (eq? tier 'cjk2) (set! (cjk-trace-jit-tier-cjk-hits b.cjk-tier) (fx+ (cjk-trace-jit-tier-cjk-hits b.cjk-tier) 1))))
  (void))

;; Commit a winning Trace-JIT proposal returned by `trace-jit-bridge-peek-chain!`
;; into `out-toks`/`out-pars` and record hit telemetry (ALWAYS GPU `0-ULP` verified).
(def (trace-jit-bridge-stage-proposal! (bridge : trace-jit-wave-bridge)
                                       (cur-tok : :fixnum)
                                       draft
                                       (tier : :symbol)
                                       (out-toks : :s32vector)
                                       (out-pars : :s32vector)
                                       (max-len : :fixnum))
  (using (b bridge :- trace-jit-wave-bridge)
    (s32vector-set! out-toks 0 cur-tok)
    (s32vector-set! out-pars 0 -1)
    (if (not (u32vector? draft))
      (begin
        (set! b.last-hit-tier 'miss)
        (values 1 #f))
      (let* ((dv   (:- draft :u32vector))
             (cap  (fxmin max-len (fx- (fxmin (s32vector-length out-toks) (s32vector-length out-pars)) 1)))
             (raw  (fxmin cap (u32vector-length dv)))
             ;; Law 37 (`EG-1d`): Truncate draft at first EOS (`<= eosIdx + 1`, zero post-EOS junk!)
             (eids b.eos-ids)
             (dn   (if (null? eids) raw
                     (let ek ((i 0))
                       (cond ((fx>= i raw) raw)
                             ((memv (u32vector-ref dv i) eids) (fx+ i 1))
                             (else (ek (fx+ i 1))))))))
        (if (fx<= dn 0)
          (begin
            (set! b.last-hit-tier 'miss)
            (values 1 #f))
          (begin
            (do ((i 0 (fx+ i 1))) ((fx>= i dn))
              (s32vector-set! out-toks (fx+ i 1) (u32vector-ref dv i))
              (s32vector-set! out-pars (fx+ i 1) i))
            (set! b.last-hit-tier tier)
            (set! b.live-hits (fx+ b.live-hits 1))
            (when b.canonical-active? (set! b.quotient-hits (fx+ b.quotient-hits 1)))
            (when (eq? tier 'lo4) (set! b.lo-hits (fx+ b.lo-hits 1)))
            (when (eq? tier 'cjk2) (set! (cjk-trace-jit-tier-cjk-hits b.cjk-tier) (fx+ (cjk-trace-jit-tier-cjk-hits b.cjk-tier) 1)))
            (values (fx+ 1 dn) #t)))))))

;; Query & immediately stage a linear macro-draft chain bounded by hardware wave caps.
(def (trace-jit-bridge-propose-chain! (bridge : trace-jit-wave-bridge)
                                      (cur-tok : :fixnum)
                                      (out-toks : :s32vector)
                                      (out-pars : :s32vector)
                                      (room : :fixnum)
                                      (has-rec? : :boolean)
                                      (has-moe? : :boolean)
                                      (hot? : :boolean := #f))
  (let ((bcap (fxmin (s32vector-length out-toks) (s32vector-length out-pars))))
    (let-values (((_wn draft tier max-len)
                  (trace-jit-bridge-peek-chain! bridge cur-tok room has-rec? has-moe? hot? bcap)))
      (trace-jit-bridge-stage-proposal! bridge cur-tok draft tier out-toks out-pars max-len))))

;; Observe GPU-committed target-verified tokens `[out-accepted[0 .. n-acc-1]]`.
(def (trace-jit-bridge-observe-committed! (bridge : trace-jit-wave-bridge)
                                          (cur-tok : :fixnum)
                                          (out-accepted : :s32vector)
                                          (n-acc : :fixnum)
                                          (was-hit? : :boolean := #f)
                                          (canonical? : :boolean := #f)) => :void
  (using (b bridge :- trace-jit-wave-bridge)
    (when (fx> n-acc 0)
      (let-values (((q-on? hi-jit lo-jit) (%bridge-active-tiers b)))
        (let ((eff-can? (or q-on? (and canonical? (canonical-quotient-session? b.quotient-opt)))))
          (set! b.last-canonical? eff-can?)
          (%bridge-ensure-tail-tok! b cur-tok)
          (when was-hit?
            (let ((d-acc (fxmax 0 (fx- n-acc 1))))
              (set! b.live-waves-exec (fx+ b.live-waves-exec 1))
              (set! b.live-draft-acc (fx+ b.live-draft-acc d-acc))
              (cond
                ((eq? b.last-hit-tier 'cjk2) (cjk-trace-jit-tier-observe-hit! b.cjk-tier d-acc))
                ((and (eq? b.last-hit-tier 'lo4) (epistemic-trace-jit? lo-jit))
                 (set! b.lo-waves-exec (fx+ b.lo-waves-exec 1)) (set! b.lo-draft-acc (fx+ b.lo-draft-acc d-acc))
                 (epistemic-trace-jit-accepted-tokens-set!
                   (:- lo-jit epistemic-trace-jit)
                   (fx+ (epistemic-trace-jit-accepted-tokens (:- lo-jit epistemic-trace-jit)) d-acc)))
                (else (epistemic-trace-jit-accepted-tokens-set!
                        hi-jit (fx+ (epistemic-trace-jit-accepted-tokens hi-jit) d-acc))))))
          (let* ((aw    b.anchor-window)
                 (lo-w  b.lo-window)
                 (slen  b.learn-span-len)
                 (strd  b.learn-stride)
                 (spn   b.span-scratch)
                 (eids  b.eos-ids)
                 ;; Post-EOS harvest purity (`ContextDepthFederationAndMconeIsolation.lean` Thm 7 & `[RED-NEG 63]`):
                 ;; observe `[0 .. eosIdx]` inclusive of deterministic EOS, excluding all post-EOS bonus tokens!
                 (eff-n (if (null? eids)
                          n-acc
                          (let ck ((k 0))
                            (cond
                              ((fx>= k n-acc) n-acc)
                              ((memv (s32vector-ref out-accepted k) eids) (fx+ k 1))
                              (else (ck (fx+ k 1))))))))
            (hc-scoped-trace-store-observe-tokens! b.scoped-store out-accepted eff-n)
            (do ((i 0 (fx+ i 1))) ((fx>= i eff-n))
              (let ((tk (s32vector-ref out-accepted i)))
                (%bridge-push-tok! b tk)
                (set! b.gen-in-turn (fx+ b.gen-in-turn 1))
                (when b.auto-learn? (cjk-trace-jit-tier-harvest-ring! b.cjk-tier b.ring b.ring-len b.gen-in-turn b.session-seq))
                (when (and b.auto-learn?
                           (fx>= b.gen-in-turn slen)
                           (fx= (fxmodulo (fx- b.gen-in-turn slen) strd) 0))
                  (let ((s0 (fx- b.ring-len slen)))
                    (when (fx>= s0 0)
                      (do ((j 0 (fx+ j 1))) ((fx>= j slen))
                        (u32vector-set! spn j (%bridge-norm-tok b (s32vector-ref b.ring (fx+ s0 j)))))
                      (%harvest-into-tier! b hi-jit aw b.anchor-scratch spn slen eff-can?)
                      (when (epistemic-trace-jit? lo-jit)
                        (%harvest-into-tier! b (:- lo-jit epistemic-trace-jit)
                                             lo-w b.lo-scratch spn slen eff-can?))))))))))))
  (void))

;; Export privacy-preserving `< 256 B` FNV-63 sealed Byzantine gossip frames
;; strictly from the active mode's `W_hi = 6` and `W_lo = 4` tiers (`k >= min-k`).
(def (trace-jit-bridge-export-gossip-frames
       (bridge : trace-jit-wave-bridge)
       min-k: (min-k : :fixnum := (.@ KernelHardwareEnvelope. min-k-anonymity)))
  => :list
  (using (b bridge :- trace-jit-wave-bridge)
    (trace-jit-bridge-flush-tail! b)
    (let-values (((_q-on? hi-jit lo-jit) (%bridge-active-tiers b)))
      (let* ((mfp (epistemic-trace-jit-model-fingerprint hi-jit))
             (out '())
             (emit-tier!
              (lambda (jit w)
                (hash-for-each
                  (lambda (_ah cart)
                    (when (and (trace-cartridge? cart)
                               (fx>= (trace-cartridge-k-anonymity (:- cart trace-cartridge)) min-k))
                      (set! out (cons (trace-jit-encode-gossip-frame
                                        mfp (:- cart trace-cartridge) anchor-window: w)
                                      out))))
                  (epistemic-trace-jit-active jit)))))
        (emit-tier! hi-jit b.anchor-window)
        (when (epistemic-trace-jit? lo-jit)
          (emit-tier! (:- lo-jit epistemic-trace-jit) b.lo-window))
        (reverse out)))))

;; Admit ONE `< 256 B` Byzantine gossip frame fail-closed: validates magic, size,
;; FNV-63 seal, exact `model-fingerprint`, `k >= 8`, supported window `W ∈ {hi, lo}`,
;; strict mode parity (`[RED-NEG 47]`), and canonical token idempotence (`[RED-NEG 46]`).
(def (trace-jit-bridge-admit-gossip-frame! (bridge : trace-jit-wave-bridge) (frame : :u8vector))
  (using (b bridge :- trace-jit-wave-bridge)
    (let-values (((q-on? hi-jit lo-jit) (%bridge-active-tiers b)))
      (let ((w (trace-jit-gossip-frame-window frame)))
        (cond
          ((fx= w b.anchor-window)
           (trace-jit-admit-gossip-frame!
             hi-jit frame require-canonical?: q-on? quotient-opt: b.quotient-opt))
          ((and (epistemic-trace-jit? lo-jit) (fx= w b.lo-window))
           (trace-jit-admit-gossip-frame!
             (:- lo-jit epistemic-trace-jit) frame
             require-canonical?: q-on? quotient-opt: b.quotient-opt))
          (else
           (epistemic-trace-jit-gossip-rejected-set!
             hi-jit (fx+ (epistemic-trace-jit-gossip-rejected hi-jit) 1))
           (values #f 'unsupported-anchor-window)))))))

;; Admit a batch of `< 256 B` Byzantine gossip frames, returning `(values admitted rejected)`.
(def (trace-jit-bridge-admit-gossip-batch! (bridge : trace-jit-wave-bridge) (frames : :list))
  (let lp ((xs frames) (ok-n 0) (rej-n 0))
    (if (null? xs)
      (values ok-n rej-n)
      (let-values (((ok? _why) (trace-jit-bridge-admit-gossip-frame! bridge (:- (car xs) :u8vector))))
        (if ok?
          (lp (cdr xs) (fx+ ok-n 1) rej-n)
          (lp (cdr xs) ok-n (fx+ rej-n 1)))))))

(def (trace-jit-bridge-stats (bridge : trace-jit-wave-bridge)) => :list
  (using (b bridge :- trace-jit-wave-bridge)
    (let-values (((q-on? hi-jit lo-jit) (%bridge-active-tiers b)))
      (let* ((jst  (trace-jit-stats hi-jit))
             (jlo  (and (epistemic-trace-jit? lo-jit) (trace-jit-stats (:- lo-jit epistemic-trace-jit))))
             (lo-a (if jlo (hash-ref jlo 'active-cartridges 0) 0))
             (lo-g (if jlo (hash-ref jlo 'gossip-admitted 0) 0))
             (lo-r (if jlo (hash-ref jlo 'gossip-rejected 0) 0)))
        `((model-fingerprint . ,(epistemic-trace-jit-model-fingerprint hi-jit)) (canonical-mode? . ,q-on?)
          (anchor-window . ,b.anchor-window) (lo-anchor-window . ,b.lo-window)
          (learn-span-len . ,b.learn-span-len) (session-seq . ,b.session-seq)
          (active-cartridges . ,(fx+ (hash-ref jst 'active-cartridges 0) lo-a))
          (active-hi-cartridges . ,(hash-ref jst 'active-cartridges 0)) (active-lo-cartridges . ,lo-a)
          (staged-candidates . ,(hash-ref jst 'staged-candidates 0))
          (live-proposals . ,b.live-proposals) (live-hits . ,b.live-hits)
          (live-waves-exec . ,b.live-waves-exec) (live-draft-acc . ,b.live-draft-acc)
          (lo-hits . ,b.lo-hits) (lo-waves-exec . ,b.lo-waves-exec) (lo-draft-acc . ,b.lo-draft-acc)
          (quotient-hits . ,b.quotient-hits) (quotient-spans-harvest . ,b.quotient-spans-harvest)
          (lo-maxwell-admitted? . ,(%bridge-admit-lo? b #f #f))
          (spans-harvested . ,b.spans-harvested) (spans-promoted . ,b.spans-promoted)
          (gossip-admitted . ,(fx+ (hash-ref jst 'gossip-admitted 0) lo-g))
          (gossip-rejected . ,(fx+ (hash-ref jst 'gossip-rejected 0) lo-r))
          (cjk-tier . ,(cjk-trace-jit-tier-stats b.cjk-tier)))))))

(.def (TraceJitWaveBridge. self [AlgorithmEngineBase. TraceJitCascadePolicy.])
  feature-name:        'decode-live-gpu-trace-jit-wave-bridge
  implementation-name: 'relocatable-nonprefix-w6-w4-quotient-cascade-byzantine-gossip-gpu-wave-bridge
  zero-ulp-exact?:     #t
  model-fingerprint:       trace-jit-model-fingerprint-from-graph
  linear-wave-cap:         trace-jit-linear-wave-cap
  tile-aligned-wave-width: trace-jit-tile-aligned-wave-width
  tile-aligned-span-len:   trace-jit-tile-aligned-span-len
  create:              create-trace-jit-wave-bridge
  set-quotient!:       trace-jit-bridge-set-quotient!
  set-eos-ids!:        trace-jit-bridge-set-eos-ids!
  tier-window:         trace-jit-bridge-tier-window
  reset-context!:      trace-jit-bridge-reset-context!
  seed-tokens!:        trace-jit-bridge-seed-tokens!
  peek-chain!:         trace-jit-bridge-peek-chain!
  stage-proposal!:     trace-jit-bridge-stage-proposal!
  propose-chain!:      trace-jit-bridge-propose-chain!
  observe-committed!:  trace-jit-bridge-observe-committed!
  trim-ring!:          trace-jit-bridge-trim-ring!
  export-gossip:       trace-jit-bridge-export-gossip-frames
  admit-gossip!:       trace-jit-bridge-admit-gossip-frame!
  stats:               trace-jit-bridge-stats)
