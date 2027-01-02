;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/jepa-speculative-cascade
;;; Plane:     Server.SpeculativePlane (Direct Unidirectional Consumer of `Runtime.Jepa`)
;;;
;;; Zero-Bridge Live Neural JEPA Speculative Draft Tail Pruning, Multi-Branch
;;; Speculative Quotient Coalescing, and Reusable-Pool Layer-Major SMP `0-ULP`
;;; Target Verification (`< 400` LOC, `BRIDGE_REFS = 0`, zero C/FFI, zero mutexes).

(import :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/algorithms/vocab-bitset vocab-bitset?)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/jepa/speculative-draft-quotient
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch)

(export
  (struct-out jepa-spec-wave-request)
  (struct-out jepa-spec-branch-commit)
  (struct-out jepa-spec-neural-wave-receipt)
  default-jepa-spec-cascade-telemetry-sink
  jepa-spec-cascade-metrics
  reset-jepa-spec-cascade-metrics!
  make-jepa-spec-wave-request-spec
  spec-cascade-filter-and-verify-jepa-wave!
  spec-cascade-verify-0ulp-target-equivalence!)

(declare (block) (standard-bindings) (extended-bindings))

(def +jepa-spec-cascade-tel-slots+
  '((spec-waves-executed . 0)
    (raw-draft-branches . 1)
    (quotient-leader-branches . 2)
    (blind-target-verify-rows . 3)
    (jepa-target-verify-rows . 4)
    (committed-tokens-total . 5)
    (cliff-exact-verifications . 6)
    (zero-ulp-parity-audits . 7)))

(def default-jepa-spec-cascade-telemetry-sink
  (make-still-telemetry-sink
    8 '(jsc-waves-executed
        jsc-raw-branches
        jsc-leader-branches
        jsc-blind-verify-rows
        jsc-jepa-verify-rows
        jsc-committed-tokens
        jsc-cliff-exact
        jsc-0ulp-audits)))

(def (%jsc-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-jepa-spec-cascade-telemetry-sink slot delta))
  (void))

(def (%jsc-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-jepa-spec-cascade-telemetry-sink slot)))
    s))

(def (reset-jepa-spec-cascade-metrics!) => :void
  (telemetry-sink-reset! default-jepa-spec-cascade-telemetry-sink)
  (void))

(def (jepa-spec-cascade-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%jsc-tel-ref (cdr kv)))) +jepa-spec-cascade-tel-slots+))

(defstruct jepa-spec-wave-request
  ((req-id                 : :symbol)
   (seq                    : emmu-seq)
   (anchor-pos             : :fixnum)
   (anchor-tok             : :fixnum)
   (draft-tokens           : :list)
   (mask-or-u64            : :t)
   (causal-support-mask    : :integer)
   (plasticity-cone        : :t)
   (step-clause-ids        : :list)
   (step-margins-milli     : :list)
   (draft-latent-overrides : :list)
   (anchor-latent-override : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade#jepa-spec-wave-request)

(defstruct jepa-spec-branch-commit
  ((req-id               : :symbol)
   (leader-req-id        : :symbol)
   (coalesced-follower?  : :boolean)
   (raw-draft-len        : :fixnum)
   (surviving-draft-len  : :fixnum)
   (accepted-draft-count : :fixnum)
   (committed-tokens     : :list)
   (final-logits-fnv64   : :integer)
   (target-rows-executed : :fixnum)
   (cliff-exact-verify?  : :boolean)
   (trajectory-status    : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade#jepa-spec-branch-commit)

(defstruct jepa-spec-neural-wave-receipt
  ((branch-commits          : :list)
   (jepa-quotient-receipt   : jepa-speculative-cascade-receipt)
   (raw-branches            : :fixnum)
   (quotient-leader-waves   : :fixnum)
   (coalesced-followers     : :fixnum)
   (blind-verify-rows       : :fixnum)
   (jepa-planned-rows       : :fixnum)
   (actual-executed-rows    : :fixnum)
   (total-committed-tokens  : :fixnum)
   (smp-batch-waves         : :fixnum)
   (shannon-verify-row-gain : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade#jepa-spec-neural-wave-receipt)

(def (make-jepa-spec-wave-request-spec
       (req-id : :symbol)
       (seq : emmu-seq)
       (anchor-pos : :fixnum)
       (anchor-tok : :fixnum)
       (draft-tokens : :list)
       mask-or-u64:            (mask #f)
       causal-support-mask:    (cmask #b01)
       plasticity-cone:        (cone #f)
       step-clause-ids:        (cids '())
       step-margins-milli:     (margins '())
       draft-latent-overrides: (lat-overrides '())
       anchor-latent-override: (anc-override #f))
  => jepa-spec-wave-request
  (make-jepa-spec-wave-request
    req-id seq anchor-pos anchor-tok draft-tokens mask cmask cone
    cids margins lat-overrides anc-override))

(def (%mask-active? m) => :boolean
  (or (vocab-bitset? m) (and (integer? m) (> m 0))))

(def (%grammar-tag m) => :integer
  (cond
    ((vocab-bitset? m) -1)
    ((and (integer? m) (> m 0)) (:- m :integer))
    (else 0)))

(def (%list-nth-or xs (idx : :fixnum) default)
  (let lp ((rest xs) (i 0))
    (cond
      ((null? rest) default)
      ((fx= i idx) (car rest))
      (else (lp (cdr rest) (fx+ i 1))))))

(def (%probe-anchor-latent! model (seq : emmu-seq) (pos : :fixnum) (tok : :fixnum) (pl : :fixnum))
  => :f32vector
  (let* ((hdim (fxmax 1 (model-hidden-dim model)))
         (hbuf (make-f32vector hdim 0.0))
         (fk   (emmu-seq-fork seq)))
    (if (not fk)
      hbuf
      (try
        (forward-row-step! model fk pos tok #f #f 0 pl #f hbuf)
        hbuf
        (finally
          (emmu-seq-release-all! fk))))))

(def (%build-jepa-draft-branch
       (jepa-rt : jepa-world-runtime)
       model
       (req : jepa-spec-wave-request)
       (pl : :fixnum))
  => jepa-draft-branch-spec
  (using (r req :- jepa-spec-wave-request)
    (let* ((z-anc  (if (f32vector? r.anchor-latent-override)
                     (:- r.anchor-latent-override :f32vector)
                     (%probe-anchor-latent! model r.seq r.anchor-pos r.anchor-tok pl)))
           (gram?  (%mask-active? r.mask-or-u64))
           (gtag   (%grammar-tag r.mask-or-u64)))
      (let lp ((dtoks r.draft-tokens) (idx 0) (z-cur z-anc) (acc '()))
        (if (null? dtoks)
          (make-jepa-draft-branch-spec
            r.req-id r.anchor-tok z-anc r.plasticity-cone
            r.causal-support-mask gtag (reverse acc))
          (let* ((dtok   (:- (car dtoks) :fixnum))
                 (ov     (%list-nth-or r.draft-latent-overrides idx #f))
                 (z-step (if (f32vector? ov)
                           (:- ov :f32vector)
                           (jepa-world-predict-next-latent
                             jepa-rt z-cur dtok plasticity-cone: r.plasticity-cone)))
                 (mg     (:- (%list-nth-or r.step-margins-milli idx 180) :fixnum))
                 (cid    (:- (%list-nth-or r.step-clause-ids idx 0) :fixnum))
                 (probe  (make-jepa-draft-step-probe dtok dtok z-step mg 8 gram? cid)))
            (lp (cdr dtoks) (fx+ idx 1) z-step (cons probe acc))))))))

(defstruct %leader-verify-slot
  ((req          : jepa-spec-wave-request)
   (verdict      : jepa-draft-trajectory-verdict)
   (surv-vec     : :vector)
   (step-idx     : :fixnum)
   (cur-pos      : :fixnum)
   (cur-tok      : :fixnum)
   (accepted     : :fixnum)
   (rows-ran     : :fixnum)
   (committed-rv : :list)
   (last-fnv64   : :integer)
   (alive?       : :boolean))
  final: #t)

;; ── 1. Zero-Bridge JEPA Speculative Filter + Layer-Major SMP Target Verify ───

(def (spec-cascade-filter-and-verify-jepa-wave!
       (jepa-rt : jepa-world-runtime)
       model
       (requests : :list)
       probe-layers:        (pl-opt : :fixnum := 1)
       smp-workers:         (smp-w : :fixnum := 4)
       prune-ceiling-milli: (prune-ceil-opt #f)
       proto:               (proto JepaSpeculativeCascadeProto.))
  => jepa-spec-neural-wave-receipt
  (let* ((nl      (fxmax 2 (model-n-layers model)))
         (pl      (fxmin (fx- nl 1) (fxmax 1 pl-opt)))
         (req-tbl (make-hash-table-eq))
         (_fill   (for-each (lambda (r)
                              (hash-put! req-tbl (jepa-spec-wave-request-req-id r) r))
                            requests))
         (branches (map (lambda (r) (%build-jepa-draft-branch jepa-rt model r pl)) requests))
         (leaders-rev '())
         (q-rcpt  (jepa-coalesce-speculative-draft-branches!
                    jepa-rt branches
                    (lambda (b v)
                      (let* ((bid (jepa-draft-branch-spec-branch-id b))
                             (req (:- (hash-get req-tbl bid) jepa-spec-wave-request))
                             (sv  (list->vector (jepa-draft-trajectory-verdict-surviving-tokens v)))
                             (sl  (make-%leader-verify-slot
                                    req v sv 0
                                    (jepa-spec-wave-request-anchor-pos req)
                                    (jepa-spec-wave-request-anchor-tok req)
                                    0 0 '() 0 #t)))
                        (set! leaders-rev (cons sl leaders-rev))
                        sl))
                    prune-ceiling-milli: prune-ceil-opt
                    proto: proto))
         (leaders-v (list->vector (reverse leaders-rev)))
         (u-cnt     (vector-length leaders-v))
         (bc        (and (fx> u-cnt 0) (batch-ctx-create model (fxmax 4 u-cnt) 256)))
         (b-waves   0))
    (when bc (batch-set-smp-workers! bc (fxmax 1 smp-w)))
    (try
      ;; Execute synchronized layer-major SMP target verification waves across all `U` quotient leaders.
      ;; Every row pushed onto `leader.req.seq` corresponds to an ALREADY verified prefix token,
      ;; so `leader.req.seq` never accumulates unverified speculative KV/SSM state!
      (when bc
        (let wave-lp ()
          (batch-reset! bc)
          (let ((slot-map (make-vector u-cnt -1))
                (n-pushed 0))
            (let ulp ((u 0))
              (when (fx< u u-cnt)
                (using (sl (:- (vector-ref leaders-v u) %leader-verify-slot) :- %leader-verify-slot)
                  (when sl.alive?
                    (let ((ridx (batch-push! bc
                                             (jepa-spec-wave-request-seq sl.req)
                                             sl.cur-pos sl.cur-tok
                                             (jepa-spec-wave-request-mask-or-u64 sl.req))))
                      (when (fx>= ridx 0)
                        (vector-set! slot-map n-pushed u)
                        (set! n-pushed (fx+ n-pushed 1))))))
                (ulp (fx+ u 1))))
            (when (fx> n-pushed 0)
              (batch-exec! model bc 1)
              (set! b-waves (fx+ b-waves 1))
              (let rlp ((p 0))
                (when (fx< p n-pushed)
                  (let* ((u   (vector-ref slot-map p))
                         (nt  (batch-result-token bc p))
                         (fnv (u64vector-ref (batch-context-logits-fnv64 bc) p)))
                    (using (sl (:- (vector-ref leaders-v u) %leader-verify-slot) :- %leader-verify-slot)
                      (set! sl.rows-ran (fx+ sl.rows-ran 1))
                      (set! sl.committed-rv (cons nt sl.committed-rv))
                      (set! sl.last-fnv64 fnv)
                      (let ((slen (vector-length sl.surv-vec)))
                        (if (and (fx< sl.step-idx slen)
                                 (fx= nt (:- (vector-ref sl.surv-vec sl.step-idx) :fixnum)))
                          (begin
                            (set! sl.accepted (fx+ sl.accepted 1))
                            (set! sl.cur-pos (fx+ sl.cur-pos 1))
                            (set! sl.cur-tok nt)
                            (set! sl.step-idx (fx+ sl.step-idx 1)))
                          (set! sl.alive? #f)))))
                  (rlp (fx+ p 1))))
              (wave-lp)))))
      (finally
        (when bc (batch-ctx-destroy! bc))))
    ;; Assemble per-branch commit receipts (preserving exact input request order).
    (let* ((v-tbl (make-hash-table-eq))
           (_vt   (for-each (lambda (v)
                              (hash-put! v-tbl (jepa-draft-trajectory-verdict-branch-id v) v))
                            (jepa-speculative-cascade-receipt-trajectory-verdicts q-rcpt)))
           (exec-rows 0)
           (tot-comm  0)
           (commits
             (map (lambda (oc)
                    (let* ((bid (car oc))
                           (sl  (:- (cdr oc) %leader-verify-slot))
                           (v   (:- (hash-get v-tbl bid) jepa-draft-trajectory-verdict))
                           (lid (jepa-spec-wave-request-req-id (%leader-verify-slot-req sl)))
                           (fl? (not (eq? bid lid)))
                           (cms (reverse (%leader-verify-slot-committed-rv sl)))
                           (ran (if fl? 0 (%leader-verify-slot-rows-ran sl))))
                      (set! exec-rows (fx+ exec-rows ran))
                      (set! tot-comm (fx+ tot-comm (length cms)))
                      (make-jepa-spec-branch-commit
                        bid lid fl?
                        (jepa-draft-trajectory-verdict-raw-draft-len v)
                        (jepa-draft-trajectory-verdict-surviving-draft-len v)
                        (%leader-verify-slot-accepted sl)
                        cms
                        (%leader-verify-slot-last-fnv64 sl)
                        ran
                        (jepa-draft-trajectory-verdict-cliff-exact-verify? v)
                        (jepa-draft-trajectory-verdict-status v))))
                  (jepa-speculative-cascade-receipt-branch-outcomes q-rcpt)))
           (blind-r (jepa-speculative-cascade-receipt-blind-verify-rows q-rcpt))
           (plan-r  (jepa-speculative-cascade-receipt-jepa-verify-rows q-rcpt))
           (gain    (fl/ (fixnum->flonum (fxmax 1 blind-r))
                         (fixnum->flonum (fxmax 1 exec-rows)))))
      (%jsc-tel! 0 1)
      (%jsc-tel! 1 (length requests))
      (%jsc-tel! 2 u-cnt)
      (%jsc-tel! 3 blind-r)
      (%jsc-tel! 4 exec-rows)
      (%jsc-tel! 5 tot-comm)
      (%jsc-tel! 6 (jepa-speculative-cascade-receipt-cliff-exact-branches q-rcpt))
      (make-jepa-spec-neural-wave-receipt
        commits q-rcpt (length requests) u-cnt
        (jepa-speculative-cascade-receipt-coalesced-followers q-rcpt)
        blind-r plan-r exec-rows tot-comm b-waves gain))))

;; ── 2. Falsifiable `0-ULP` Target Decode Equivalence Audit ───────────────────

(def (spec-cascade-verify-0ulp-target-equivalence!
       model
       (ref-seq : emmu-seq)
       (anchor-pos : :fixnum)
       (anchor-tok : :fixnum)
       (mask-or-u64 : :t)
       (commit : jepa-spec-branch-commit))
  => :boolean
  (using (c commit :- jepa-spec-branch-commit)
    (let ((nl  (model-n-layers model))
          (fk  (emmu-seq-fork ref-seq)))
      (if (not fk)
        #f
        (try
          (let lp ((toks c.committed-tokens)
                   (pos anchor-pos)
                   (in-tok anchor-tok)
                   (last-fnv 0))
            (if (null? toks)
              (let ((ok? (= last-fnv c.final-logits-fnv64)))
                (when ok? (%jsc-tel! 7 1))
                ok?)
              (let-values (((ref-nt _logits ref-fnv)
                            (forward-row-step! model fk pos in-tok mask-or-u64 #t 0 nl #f)))
                (if (not (fx= ref-nt (:- (car toks) :fixnum)))
                  #f
                  (lp (cdr toks) (fx+ pos 1) ref-nt ref-fnv)))))
          (finally
            (emmu-seq-release-all! fk)))))))
