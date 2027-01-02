;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload
;;;
;;; POO-Extensible UMA-Headroom-Adaptive MoE Residency, `L -> L+1` Co-Router
;;; Cold-to-Warm Expert Hot-Reload Actuator & Unified Single-CB Indirect
;;; Expert-Slab Dispatcher Facade (`RUNTIME_IMPORTS_SERVER=0`, zero C/FFI).
;;;
;;; Indirect table lifecycle, address sync, and profitability-gated
;;; `Concurrent-DAG` superblock assembly/execution live in
;;; `expert-slab-hot-reload-ind.ss` (re-exported identically below).

(import (only-in :clan/poo/object .def .o .@ .+ .call)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-hw-available-ram-bytes host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-swapout-pages-per-s host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-file-size)
        (only-in :tao3k/kontinuum/std/lease/host-uma-weight-profile
                 host-uma-probe-gguf-header-moe
                 host-uma-probe-gguf-weight-profile
                 host-uma-weight-profile-active-working-set-mib)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 PreWiredExpertSlabPoolPolicy. pre-wired-pool-state pre-wired-pool-ceil-mib
                 pre-wired-pool-lookup-slot pre-wired-pool-corouter-observe! pre-wired-pool-corouter-predict)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 +single-cb-max-batch+ uma-expert-slab-regime-decision uma-expert-slab-calm-headroom?
                 uma-expert-slab-adaptive-budget uma-expert-slab-burst-factor
                 single-cb-batch-admissible? bounded-kl-b1-effective-floor-q16
                 single-cb-row-floor-q16 single-cb-mode-b-block-outcome current-fused-lmhead-tail-tape)
        (only-in :tao3k/kontinuum/std/algorithms/wave-residency-convergence
                 live-single-cb-b1-cert-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 ics-bkl-mode-b-max-layer-misses)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/grouped-gemm-policy
                 WavefrontGroupedGemmPolicy. wavefront-mode-a-batch-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-effective-union-cap-pct
                 wavefront-inram-mi-preserving-union-cap-pct)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/elastic-surge-dflash-policy
                 esd-fused-surge-single-cb-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/surge-wave-union-dag-policy
                 swu-coalesced-spec-floor-q16
                 swu-surge-lmhead-tail-fuse-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/tri-tier-pyramid-policy
                 ttp-row0-root-floor-q16
                 ttp-mode-a-full-single-cb-admissible?
                 ttp-tri-tier-spec-union-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/acceptance-preserving-union-cap-policy
                 acp-spec-union-cap-pct
                 acp-speculative-union-cap
                 acp-resident-spec-floor-q16)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/superwave-roofline-policy
                 superwave-speculative-union-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/hardware-roofline-shannon-policy
                 shannon-roofline-union-cap-pct)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/register-direct-roofline-shannon-policy
                 shannon-ultra-low-entropy-union-cap-pct)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence ChatWaveConvergenceSpec.)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot active-headroom-bkl-single-cb-min-cap-pct)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-single-cb-max-layer-misses)
        (only-in :tao3k/kontinuum/profiles/inference/headroom-overclock
                 ExpertSlabHotReloadDefaultSpec.
                 MoeHeadroomOverclockPolicy.
                 headroom-overclock-desc-hot-experts-mib
                 headroom-overclock-desc-lookahead-ring-mib)
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "wavefront-residency-algebra.ss"
        "expert-slab-coalesced-ind.ss"
        "expert-slab-hot-reload-ind.ss")

(export
  (import: "expert-slab-hot-reload-ind.ss")
  current-single-cb-superblock-layers
  current-fused-ind-live-emp-p-milli
  ExpertSlabHotReloadPolicy.
  (struct-out expert-slab-hot-reload-state)
  create-expert-slab-hot-reload-state
  expert-slab-select-residency-regime
  expert-slab-compute-adaptive-pool-config
  expert-slab-hot-reload-begin-wave!
  expert-slab-hot-reload-step!
  expert-slab-trigger-context-hot-reload!
  expert-slab-hot-reload-stats
  expert-slab-ind-try-submit!
  expert-slab-ind-try-submit-b1!)

(declare (block) (standard-bindings) (extended-bindings))

(def current-single-cb-superblock-layers (make-parameter #f))
(def current-fused-ind-live-emp-p-milli (make-parameter 0))

;; Open POO policy prototype backed by validated L1 `json-proto` defaults
;; (`profiles/inference/specs/expert-slab-hot-reload-default.json`).
(.def (ExpertSlabHotReloadPolicy. @ [ExpertSlabHotReloadDefaultSpec.]))

(defstruct expert-slab-hot-reload-state
  ((n-layers : :fixnum) (policy : :t) (prev-top1 : :fixnum) (advised-by-layer : :vector)
   (wave-counter : :fixnum) (prefetch-ok? : :boolean) (corouter-obs : :fixnum)
   (advise-calls : :fixnum) (advise-experts : :fixnum) (advise-hits : :fixnum)
   (advise-skips : :fixnum) (context-triggers : :fixnum) (advised-seen-u8 : :u8vector))
  transparent: #t final: #t id: tao3k/kontinuum#expert-slab-hot-reload-state)

(def (create-expert-slab-hot-reload-state
       (n-layers : :fixnum)
       policy: (policy : :t := ExpertSlabHotReloadPolicy.)) => expert-slab-hot-reload-state
  (def nl (fxmax 0 n-layers))
  (make-expert-slab-hot-reload-state
    nl policy -1 (make-vector (fxmax 1 nl) '())
    0 #t 0 0 0 0 0 0 (make-u8vector (fx* (fxmax 1 nl) 256) 0)))

(def (%live-host-uma-snapshot)
  (def tel  (host-os-detailed-memory-telemetry))
  (def eff  (host-memory-telemetry-effective-avail-mib tel))
  (def avmb (if (fx> eff 0)
              eff
              (let ((ab (host-hw-available-ram-bytes)))
                (if (and (integer? ab) (> ab 0)) (:- (quotient ab 1048576) :fixnum) 0))))
  (values avmb
          (host-memory-telemetry-swapout-pages-per-s tel)
          (host-memory-telemetry-kernel-pressure-level tel)
          (host-memory-telemetry-total-ram-mib tel)))

(def (%file-mib (path : :string)) => :fixnum
  (if (and (string? path) (fx> (string-length path) 0) (host-storage-file-exists? path))
    (let ((sz (host-storage-file-size path)))
      (if (and (integer? sz) (> sz 0)) (:- (quotient (+ sz 1048575) 1048576) :fixnum) 0))
    0))

(def (expert-slab-select-residency-regime
       mode (gguf-path : :string) (kv-scratch-mib : :fixnum := 640)
       policy: (policy : :t := ExpertSlabHotReloadPolicy.)) => :symbol
  (let-values (((_arch ec eu) (host-uma-probe-gguf-header-moe gguf-path)))
    (def moe? (and (fx>= ec 2) (fx>= eu 1) (fx< eu ec)))
    (if (or (not moe?) (not mode) (eq? mode 'off) (eq? mode 'monolithic)
            (eq? mode 'sliced) (eq? mode 'law31)
            (eq? mode 'pool) (eq? mode 'law32) (eq? mode 'on) (eq? mode #t))
      (uma-expert-slab-regime-decision moe? mode 0 kv-scratch-mib 0 0 0 3072)
      (let ((fmib (%file-mib gguf-path)))
        (let-values (((avmb swps prs tram) (%live-host-uma-snapshot)))
          (def pct    (fxquotient (fx* (fxmax 0 tram) 5) 100))
          (def um-mrg (if (fx>= tram 12288) (fxmin 2048 (fxmax 512 pct)) pct))
          (def pol-m  (fxmax 0 (:- (.@ policy mono-safety-margin-mib) :fixnum)))
          (uma-expert-slab-regime-decision
            moe? mode fmib kv-scratch-mib avmb swps prs (fxmax pol-m um-mrg)))))))

(def (expert-slab-compute-adaptive-pool-config
       (gpath : :string) (nl : :fixnum) (E : :fixnum) (K : :fixnum)
       (sbyte : :integer) (dkvmib : :fixnum)
       explicit-cap: (exp-cap : :t := #f)
       policy: (policy : :t := ExpertSlabHotReloadPolicy.))
  (def wprof   (host-uma-probe-gguf-weight-profile gpath 640 read-only-mmap?: #t per-expert-sliced-gpu?: #t))
  (def min-k   (fx+ dkvmib (fx+ 1 (:- (pre-wired-pool-ceil-mib (* nl K sbyte)) :fixnum))))
  (def um2a-fl (fxmax min-k (host-uma-weight-profile-active-working-set-mib wprof)))
  (def full-m  (fx+ dkvmib (:- (pre-wired-pool-ceil-mib (* nl E sbyte)) :fixnum)))
  (def margin  (fxmax 0 (:- (.@ policy pool-safety-margin-mib) :fixnum)))
  (def pf-k    (fxmax 1 (:- (.@ policy lookahead-prefetch-k) :fixnum)))
  (let-values (((avmb swps prs _tram) (%live-host-uma-snapshot)))
    (def calm?   (uma-expert-slab-calm-headroom? avmb swps prs margin))
    (def usable  (if calm? (fx- avmb (fxmax 4096 margin)) um2a-fl))
    (def cap-req (if (and (fixnum? exp-cap) (fx> exp-cap 0))
                   (fx+ dkvmib (:- (pre-wired-pool-ceil-mib (* nl exp-cap sbyte)) :fixnum))
                   0))
    (def oc-ext  (if (and calm? (fx> usable um2a-fl))
                   (let ((desc (.call MoeHeadroomOverclockPolicy. .allocate usable um2a-fl)))
                     (fx+ (headroom-overclock-desc-hot-experts-mib desc)
                          (headroom-overclock-desc-lookahead-ring-mib desc)))
                   0))
    (def budget  (uma-expert-slab-adaptive-budget um2a-fl full-m avmb swps prs margin oc-ext cap-req))
    (def burst   (uma-expert-slab-burst-factor budget um2a-fl cap-req E K))
    (def ppol    (if (and (fx= burst 4) (fx= pf-k 4))
                   PreWiredExpertSlabPoolPolicy.
                   (.+ PreWiredExpertSlabPoolPolicy.
                       (.o max-burst-factor: burst corouter-prefetch-k: pf-k))))
    (values budget ppol)))

(def (expert-slab-hot-reload-begin-wave! (st : expert-slab-hot-reload-state)) => :void
  (using (s st :- expert-slab-hot-reload-state)
    (set! s.prev-top1 -1)
    (set! s.wave-counter (fx+ s.wave-counter 1)))
  (void))

(def (expert-slab-hot-reload-step!
       (st : expert-slab-hot-reload-state) prog (pool : pre-wired-pool-state)
       (lays : :vector) (li : :fixnum) (cur-eids : :list)
       (lay-gu-path-fn : :procedure) (lay-gu-off-fn : :procedure) (lay-gu-stride-fn : :procedure)
       (lay-dn-path-fn : :procedure) (lay-dn-off-fn : :procedure) (lay-dn-stride-fn : :procedure)) => :void
  (using (s st :- expert-slab-hot-reload-state)
    (def nl   (vector-length lays))
    (def ptop s.prev-top1)
    (when (and (fx>= li 0) (fx< li (vector-length s.advised-by-layer)))
      (let ((prev-adv (vector-ref s.advised-by-layer li)))
        (when (pair? prev-adv)
          (vector-set! s.advised-by-layer li '())
          (for-each
            (lambda (eid)
              (when (memv eid prev-adv)
                (set! s.advise-hits (fx+ s.advise-hits 1))))
            cur-eids))))
    (when (and (fx> li 0) (fx>= ptop 0) (pair? cur-eids))
      (pre-wired-pool-corouter-observe! pool (fx- li 1) ptop cur-eids)
      (set! s.corouter-obs (fx+ s.corouter-obs 1)))
    (if (pair? cur-eids)
      (let ((top1 (:- (car cur-eids) :fixnum)) (nxt (fx+ li 1)))
        (set! s.prev-top1 top1)
        (when (fx< nxt nl)
          (let ((preds (pre-wired-pool-corouter-predict pool li top1)))
            (when (pair? preds)
              (if (not s.prefetch-ok?)
                (set! s.advise-skips (fx+ s.advise-skips (length preds)))
                (let ((unseen (let lp ((r preds) (a '()))
                                (if (null? r) (reverse a)
                                  (let* ((eid (car r)) (sidx (fx+ (fx* nxt 256) (fxand eid 255))))
                                    (lp (cdr r) (if (and (fx>= eid 0) (fx< sidx (u8vector-length s.advised-seen-u8))
                                                         (fx= (u8vector-ref s.advised-seen-u8 sidx) 0))
                                                  (cons eid a) a)))))))
                  (when (pair? unseen)
                    (let* ((nlay (vector-ref lays nxt))
                           (gp (lay-gu-path-fn nlay)) (gb (lay-gu-off-fn nlay)) (gs (lay-gu-stride-fn nlay))
                           (dp (lay-dn-path-fn nlay)) (db (lay-dn-off-fn nlay)) (ds (lay-dn-stride-fn nlay)))
                      (when (fx< nxt (vector-length s.advised-by-layer))
                        (vector-set! s.advised-by-layer nxt unseen))
                      (for-each
                        (lambda (eid)
                          (u8vector-set! s.advised-seen-u8 (fx+ (fx* nxt 256) (fxand eid 255)) 1)
                          (gpu-prog-advise-file-range! prog gp (+ gb (* eid gs)) gs)
                          (gpu-prog-advise-file-range! prog dp (+ db (* eid ds)) ds)
                          (set! s.advise-calls (fx+ s.advise-calls 2))
                          (set! s.advise-experts (fx+ s.advise-experts 1)))
                        unseen)))))))))
      (set! s.prev-top1 -1)))
  (void))

(def (expert-slab-trigger-context-hot-reload!
       (st : expert-slab-hot-reload-state) prog (pool : pre-wired-pool-state)
       (lays : :vector) (layer-experts-alist : :list)
       (lay-gu-path-fn : :procedure) (lay-gu-off-fn : :procedure) (lay-gu-stride-fn : :procedure)
       (lay-dn-path-fn : :procedure) (lay-dn-off-fn : :procedure) (lay-dn-stride-fn : :procedure)) => :fixnum
  (using (s st :- expert-slab-hot-reload-state)
    (if (not s.prefetch-ok?)
      0
      (let ((nl (vector-length lays)) (n-adv 0))
        (for-each
          (lambda (entry)
            (when (and (pair? entry) (fixnum? (car entry)) (list? (cdr entry)))
              (let ((li (:- (car entry) :fixnum)))
                (when (and (fx>= li 0) (fx< li nl))
                  (let* ((lay (vector-ref lays li))
                         (gp (lay-gu-path-fn lay)) (gb (lay-gu-off-fn lay)) (gs (lay-gu-stride-fn lay))
                         (dp (lay-dn-path-fn lay)) (db (lay-dn-off-fn lay)) (ds (lay-dn-stride-fn lay)))
                    (for-each
                      (lambda (eid)
                        (when (and (fixnum? eid) (fx< (pre-wired-pool-lookup-slot pool li eid) 0))
                          (gpu-prog-advise-file-range! prog gp (+ gb (* eid gs)) gs)
                          (gpu-prog-advise-file-range! prog dp (+ db (* eid ds)) ds)
                          (set! n-adv (fx+ n-adv 1))
                          (set! s.advise-calls (fx+ s.advise-calls 2))
                          (set! s.advise-experts (fx+ s.advise-experts 1))))
                      (cdr entry)))))))
          layer-experts-alist)
        (when (fx> n-adv 0) (set! s.context-triggers (fx+ s.context-triggers 1)))
        n-adv))))

(def (expert-slab-hot-reload-stats st) => :list
  (if (not (expert-slab-hot-reload-state? st))
    '()
    (using (s st :- expert-slab-hot-reload-state)
      `((hr-corouter-obs     . ,s.corouter-obs)
        (hr-advise-calls     . ,s.advise-calls)
        (hr-advise-experts   . ,s.advise-experts)
        (hr-advise-hits      . ,s.advise-hits)
        (hr-advise-skips     . ,s.advise-skips)
        (hr-context-triggers . ,s.context-triggers)
        (hr-prefetch-ok?     . ,s.prefetch-ok?)))))

;; Unified Online ROI-Gated Single-CB Indirect MoE Dispatcher for `B = 1..16`.
(def (expert-slab-ind-try-submit!
       (tbl : expert-slab-ind-table) prog (enc : graph-tape-encoder) (pool : pre-wired-pool-state)
       hrst (all-lays : :vector) (lvec : :vector) (B : :fixnum)
       (op-start : :fixnum) (op-end : :fixnum) (pos0 : :fixnum) (lm? : :boolean) (akb : :fixnum)
       (cert-alpha-q16 : :fixnum) (res-floor-q16 : :fixnum) (run-exact-subrange! : :procedure)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (lay-gu-path-fn : :procedure) (lay-gu-off-fn : :procedure) (lay-gu-stride-fn : :procedure)
       (lay-dn-path-fn : :procedure) (lay-dn-off-fn : :procedure) (lay-dn-stride-fn : :procedure))
  (using (t tbl :- expert-slab-ind-table)
    (def ck     (cond ((fx>= res-floor-q16 65536) 'zero-ulp-exact)
                      ((fx>= res-floor-q16 52429) 'argmax-invariant)
                      (else 'bounded-kl)))
    (def ck-rk  (case ck ((zero-ulp-exact) 2) ((argmax-invariant) 1) (else 0)))
    (def q2-ext (if (fx>= ck-rk 2) 0 t.q2-surge-cap-extra))
    (def sg-ext (fx+ t.surge-cap-extra q2-ext))
    (def E      t.n-experts)
    (def cap    (fxmin E (fx+ t.cap-per-layer sg-ext)))
    (def K      t.top-k)
    (def cd     t.cooldown-left)
    (def fl-eff (bounded-kl-b1-effective-floor-q16 ck res-floor-q16))
    (def bkl-p  (fxmax 25 (fxmin 75 (active-headroom-bkl-single-cb-min-cap-pct))))
    (def ex-p   (:- (.@ ChatWaveConvergenceSpec. exact-min-cap-pct) :fixnum))
    (def surge-1cb?
      (esd-fused-surge-single-cb-admissible?
        t.closed? (and (gpu-prog-has-recurrent? prog) #t) t.t2-ready?
        B +single-cb-max-batch+ cd sg-ext cap E K))
    (cond
      ;; Pure-Q4 AMX indirect prefill requires 100% untagged Q4 pointers (`q2-ext == 0`);
      ;; Tri-Tier compressed pointers (Bits 62-63) must never enter untagged Q4 AMX prefill!
      ((and (fx= q2-ext 0) (fx>= (fx+ t.cap-per-layer t.surge-cap-extra) E) (fx>= B 17)
            (expert-slab-prefill-amx-ind-try-submit!
              t.coal-st t.e2addr-gu-bufs t.e2addr-dn-bufs prog enc lvec B op-start op-end pos0 lm? akb
              lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
              lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn))
       => (lambda (tk) tk))
      ((fx> cd 0) (set! t.cooldown-left (fx- cd 1)) #f)
      ((not (or surge-1cb?
                (and (single-cb-batch-admissible? t.closed? (and (gpu-prog-has-recurrent? prog) #t) B cap E cd)
                     (live-single-cb-b1-cert-admissible? B cap E fl-eff bkl-p ex-p))))
       #f)
      (else
       (let ()
         (def m        (vector-length lvec))
         (def ends     t.layer-end-ops)
         (def fl-spec0 (swu-coalesced-spec-floor-q16 ck-rk res-floor-q16 B surge-1cb?))
         (def min-live (%ind-effective-min-live tbl fl-spec0))
         (def full-cov? (and surge-1cb? (fx> E 0) (fx>= min-live E)))
         ;; `ACP-2`: Elevate speculative row mass floor on 100% resident Tri-Tier Pyramid (`E/E`)
         ;; while keeping partial-surge Over-RAM untouched.
         (def fl-spec  (acp-resident-spec-floor-q16 full-cov? ck-rk B fl-spec0))
         (def coal-ok? (expert-slab-coal-ind-admissible? t.coal-st B t.H K))
         ;; `TTP-2a`: Restore exact Row-0 Sanctity (`fl-root = 65536`) under full 100% Tri-Tier Pyramid
         ;; strictly on the coalesced `B >= 2` path (`coal-ok? = #t`), because non-coalesced `B == 1`
         ;; (`mg_moe_gu_ind_*`) treats `fl-root >= 65536` as `ZeroUlpExact` and rejects Bit-62 `Q3` pointers!
         (def fl-root  (if (and surge-1cb? (fx>= B 2) coal-ok?)
                         (ttp-row0-root-floor-q16 #t ck-rk res-floor-q16 B min-live E)
                         (single-cb-row-floor-q16 B 0 fl-eff res-floor-q16)))
         (def svx-lv   (if (and (not coal-ok?) (fx>= fl-root 65536))
                         (%ind-effective-min-live tbl 65536)
                         min-live))
         (def live-h   (:- (current-fused-ind-live-h-mbits) :fixnum))
         (def live-ep  (:- (current-fused-ind-live-emp-p-milli) :fixnum))
         (def ad-pct   (if full-cov?
                         (shannon-ultra-low-entropy-union-cap-pct
                           B ck-rk #t (fx>= live-h 0) (fxmax 0 live-h) (fxmax 0 live-ep)
                           (wavefront-inram-effective-union-cap-pct))
                         (wavefront-inram-mi-preserving-union-cap-pct
                           B ck-rk (fx>= live-h 0) (fxmax 0 live-h) (wavefront-inram-effective-union-cap-pct))))
         (def u-cap    (if full-cov?
                         (superwave-speculative-union-cap #t fl-spec B K E ad-pct)
                         (ttp-tri-tier-spec-union-cap surge-1cb? fl-spec B K cap min-live q2-ext E ad-pct)))
         (def xbytes   (fx* B (fx* t.H 4)))
         (def split    (fxmin 4 (fx- m 1)))
         (def split-op (and (fx= B 1) (fx>= m 8)
                            (s32vector-ref ends (:- (lay-idx-fn (vector-ref lvec (fx- split 1))) :fixnum))))
         (def can-split? (and (fixnum? split-op) (fx> split-op op-start) (fx< split-op op-end)))
         ;; `TTP-2b`: Lift Mode-A 1-CB to `B <= 16` when full Tri-Tier Pyramid (`min-live >= E`).
         (def full?
           (or (ttp-mode-a-full-single-cb-admissible? cap min-live E surge-1cb? coal-ok? B t.consec-clean)
               (wavefront-mode-a-batch-admissible?
                 #f B cap E fl-eff can-split? t.consec-clean
                 (:- (.@ WavefrontGroupedGemmPolicy. mode-a-promote-consec-bkl) :fixnum)
                 bkl-p ex-p (:- (.@ WavefrontGroupedGemmPolicy. mode-a-batched-max-b) :fixnum))))
         (def tb    (and (swu-surge-lmhead-tail-fuse-admissible? B cap E surge-1cb? full? t.consec-clean)
                         (current-fused-lmhead-tail-tape)))
         (def tpair (and (vector? tb) (not (vector-ref tb 2)) (cons (vector-ref tb 0) (vector-ref tb 1))))
         (def sb-ovr (current-single-cb-superblock-layers))
         (def blk-sz (if (fixnum? sb-ovr) (fxmax 2 (:- sb-ovr :fixnum)) (ect-moe-mode-b-adaptive-span cap E t.roi-score m)))
         (def raw-mm (ics-bkl-mode-b-max-layer-misses m cap E fl-eff (wave-gov-single-cb-max-layer-misses m cap E)))
         (def max-mm (if (and surge-1cb? (fx>= fl-eff 65536) (fx< (fx* cap 100) (fx* E ex-p))) 3 (fxmax raw-mm (fxquotient m 3))))
         (def (mk-chunks s0 e0 lo0 hi0 lm0?)
           (let blp ((s s0) (lo lo0) (acc '()))
             (if (fx> s e0) (reverse acc)
               (let* ((e (fxmin e0 (fx- (fx+ s blk-sz) 1))) (last? (fx= e e0))
                      (hi (if last? hi0
                            (let ((eop (s32vector-ref ends (:- (lay-idx-fn (vector-ref lvec e)) :fixnum))))
                              (if (and (fixnum? eop) (fx> eop lo) (fx< eop hi0)) eop hi0)))))
                 (blp (if (fx= hi hi0) (fx+ e0 1) (fx+ e 1)) hi
                      (cons (vector s (if (fx= hi hi0) e0 e) lo hi (and (fx= hi hi0) lm0?)) acc))))))
         (def halves (if full? (list (vector 0 (fx- m 1) op-start op-end lm?)) (mk-chunks 0 (fx- m 1) op-start op-end lm?)))
         (let hlp ((hs halves) (hits-n 0) (misses-n 0) (bailed? #f))
           (if (null? hs)
             (begin
               (unless bailed?
                 (let-values (((nroi ncd) (ect-moe-mode-b-token-roi-step t.roi-score m hits-n misses-n 0)))
                   (set! t.roi-score nroi)
                   (when (fx> ncd 0) (set! t.cooldown-left ncd))))
               (when full?
                 (if (fx= misses-n 0)
                   (let ((hits (fx+ t.fast-1cb-hits 1)))
                     (set! t.fast-1cb-hits hits)
                     (when (and (fx= B 1)
                                (expert-slab-hot-reload-state? hrst)
                                (fx= (fxmodulo hits (fxmax 1 (:- (.@ (expert-slab-hot-reload-state-policy (:- hrst expert-slab-hot-reload-state)) corouter-sample-stride) :fixnum))) 0))
                       (let lp ((idx 0) (ptop -1))
                         (when (fx< idx m)
                           (let* ((lay (vector-ref lvec idx)) (li (:- (lay-idx-fn lay) :fixnum)) (Kl (:- (lay-K-fn lay) :fixnum)))
                             (gpu-prog-read-u32! prog (:- (lay-b-ids-fn lay) :fixnum) 0 t.sample-ids-u32 Kl)
                             (let ((eids (let elp ((k 0) (a '()))
                                           (if (fx>= k Kl) (reverse a) (elp (fx+ k 1) (cons (u32vector-ref t.sample-ids-u32 k) a))))))
                               (when (and (fx> li 0) (fx>= ptop 0) (pair? eids))
                                 (pre-wired-pool-corouter-observe! pool (fx- li 1) ptop eids))
                               (lp (fx+ idx 1) (if (pair? eids) (car eids) -1))))))))
                   (set! t.fast-1cb-fallbacks (fx+ t.fast-1cb-fallbacks 1))))
               (set! t.consec-clean (if (or bailed? (fx>= misses-n 2)) 0 (fx+ t.consec-clean 1)))
               (gpu-prog-submit-tape! prog t.tape-u8 0 0))
             (let* ((h (car hs)) (htpair (and (null? (cdr hs)) tpair))
                    (s (vector-ref h 0)) (e (vector-ref h 1))
                    (lo (vector-ref h 2)) (hi (vector-ref h 3)) (hlm? (vector-ref h 4))
                    (mf (expert-slab-ind-run-superblock!
                          tbl prog enc lvec s e B lo hi pos0 hlm? akb fl-root fl-spec (and (fx< svx-lv E) (fx> lo op-start))
                          lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                          lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
                          htpair u-cap surge-1cb?)))
               (let-values (((_nroi ncd restore-x?) (single-cb-mode-b-block-outcome mf t.roi-score)))
                 (if (not restore-x?)
                   (begin
                     (when htpair (vector-set! tb 2 #t))
                     (set! t.superblock-hits (fx+ t.superblock-hits 1))
                     (hlp (cdr hs) (fx+ hits-n 1) misses-n bailed?))
                   (let* ((nm (fx+ misses-n 1))
                          (miss-li (if (fx> mf 0) (fx- mf 1) -1))
                          (mk (let flp ((k s))
                                (cond ((fx> k e) -1)
                                      ((fx= (:- (lay-idx-fn (vector-ref lvec k)) :fixnum) miss-li) k)
                                      (else (flp (fx+ k 1)))))))
                     (when (fx< mf 0) (set! t.cooldown-left (fxmax 1 ncd)))
                     (set! t.superblock-misses (fx+ t.superblock-misses 1))
                     (when (fx>= miss-li 0) (set! t.last-miss-layer miss-li))
                     (if (and (fx>= mk s) (fx<= mk e))
                       (let* ((m-lo (if (fx> mk s) (s32vector-ref ends (:- (lay-idx-fn (vector-ref lvec (fx- mk 1))) :fixnum)) lo))
                              (m-hi (if (fx= mk e) hi (s32vector-ref ends miss-li)))
                              (valid? (and (or (fx= mk s) (and (fx< svx-lv E) (fx> m-lo lo) (fx< m-lo hi)))
                                           (or (fx= mk e) (and (fx> m-hi m-lo) (fx< m-hi hi))))))
                         (when (and valid? (fx< svx-lv E) (fx> m-lo op-start))
                           (gpu-prog-copy-buf! prog t.save-x-buf (fx* miss-li xbytes) prog t.b-x 0 xbytes))
                         (cond
                           ((not valid?)
                            (when (and (fx< svx-lv E) (fx> lo op-start))
                              (gpu-prog-copy-buf! prog t.save-x-buf (fx* (:- (lay-idx-fn (vector-ref lvec s)) :fixnum) xbytes) prog t.b-x 0 xbytes))
                            (let* ((etk (run-exact-subrange! lo op-end (if lm? 1 0)))
                                   (wrc (if (fx>= etk 0) (gpu-prog-wait-ticket! prog etk) -1)))
                              (gpu-prog-release-tickets! prog)
                              (if (not (fx= wrc 0)) #f (hlp '() hits-n nm #t))))
                           ((fx>= nm max-mm)
                            (let-values (((nroi2 ncd2) (ect-moe-mode-b-token-roi-step t.roi-score m hits-n nm (fx- m mk))))
                              (set! t.roi-score nroi2) (when (fx> ncd2 0) (set! t.cooldown-left ncd2)))
                            (let* ((etk (run-exact-subrange! m-lo op-end (if lm? 1 0)))
                                   (wrc (if (fx>= etk 0) (gpu-prog-wait-ticket! prog etk) -1)))
                              (gpu-prog-release-tickets! prog)
                              (if (not (fx= wrc 0)) #f (hlp '() hits-n nm #t))))
                           (else
                            (let* ((etk (run-exact-subrange! m-lo m-hi (if (and (fx= m-hi hi) hlm?) 1 0)))
                                   (wrc (if (fx>= etk 0) (gpu-prog-wait-ticket! prog etk) -1)))
                              (gpu-prog-release-tickets! prog)
                              (if (not (fx= wrc 0)) #f
                                (begin
                                  (let ((bhk (current-fused-ind-miss-promote-hook)))
                                    (when (and surge-1cb? (procedure? bhk) (fx>= miss-li 0)) (bhk miss-li B)))
                                  (if (and (fx< mk e) (fx< m-hi hi))
                                    (hlp (append (mk-chunks (fx+ mk 1) e m-hi hi hlm?) (cdr hs)) hits-n nm bailed?)
                                    (hlp (cdr hs) hits-n nm bailed?))))))))
                       (begin
                         (when (fx> lo op-start)
                           (gpu-prog-copy-buf! prog t.save-x-buf (fx* (:- (lay-idx-fn (vector-ref lvec s)) :fixnum) xbytes) prog t.b-x 0 xbytes))
                         (let* ((etk (run-exact-subrange! lo op-end (if lm? 1 0)))
                                (wrc (if (fx>= etk 0) (gpu-prog-wait-ticket! prog etk) -1)))
                           (gpu-prog-release-tickets! prog)
                           (if (not (fx= wrc 0)) #f (hlp '() hits-n nm #t))))))))))))))))

(def (expert-slab-ind-try-submit-b1! tbl prog enc pool hrst all-lays lvec op-start op-end pos0 lm? akb . rest)
  (apply expert-slab-ind-try-submit! tbl prog enc pool hrst all-lays lvec 1 op-start op-end pos0 lm? akb rest))
