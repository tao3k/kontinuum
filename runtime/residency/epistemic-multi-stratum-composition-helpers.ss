;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-multi-stratum-composition-helpers
;;;
;;; Workspace/Receipt records, atomic worker-fault telemetry, and slab-source
;;; lookup, direct-live mount, and composed-cone memoization helpers for
;;; `EpistemicMultiStratumCompositionPipeline.`.

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-coupling
                 epistemic-context-wave-bridge? epistemic-context-bridge-seed-grounded-nodes!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset! suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool epistemic-wave-session-suffix-drv
                 epistemic-wave-session-epistemic-ctx-opt pb-session-discard-pending-r1!
                 pb-session-flush! pb-session-seed-tokens!)
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-emmu-kv-slab-codec.ss"
        "epistemic-direct-mount-slab-codec.ss"
        "epistemic-prefix-floor-disk-tier-closure.ss"
        "epistemic-direct-mount-fanout-closure.ss")

(export
  +multi-stratum-worker-faults+
  multi-stratum-worker-fault-count
  reset-multi-stratum-worker-fault-count!
  (struct-out multi-stratum-composition-workspace)
  (struct-out multi-stratum-query-receipt)
  %now-ms
  %list->s32
  %take-first
  %drop-first
  %pipeline-global-layers
  %super32-full-count
  %seed-composed-drafters!
  %kport-kv-root-opt
  %concat-cone-tokens
  %make-cone-identity
  %build-stratum-specs
  %join-cone-worker!
  %lookup-tier-slab-source
  %mount-verified-source!
  %memoize-composed-cone!)

;; ============================================================================
;; 1. Workspace & Receipt Records + Accounted Fault Telemetry (ZERO raw `box`)
;; ============================================================================

(def +multi-stratum-worker-faults+ (make-atomic-fxbox 0))
(def (multi-stratum-worker-fault-count) => :fixnum
  (atomic-fxbox-ref +multi-stratum-worker-faults+ (memory-order acquire)))
(def (reset-multi-stratum-worker-fault-count!) => :void
  (atomic-fxbox-swap! +multi-stratum-worker-faults+ 0 (memory-order acquire-release)) (void))

(defstruct multi-stratum-composition-workspace
  ((fanout-ws             : causal-fanout-workspace)
   (stratum-ranks         : :t)
   (stratum-offsets       : :t)
   (composed-constituents : :t)
   (total-corpus-tokens   : :integer)
   (cone-worker-box       : :t)
   (exact-composed-hits   : :fixnum)
   (shared-prefix-stitches : :fixnum)
   (cold-cone-compositions : :fixnum)
   (prefix-tokens-saved   : :integer)
   (transitive-defeats    : :fixnum)
   (composed-disk-spills  : :fixnum)
   (super32-anchor-pins   : :fixnum)
   (stale-or-defeated-rejects : :fixnum))
  transparent: #t final: #t)

(defstruct multi-stratum-query-receipt
  ((cone-id                : :string)
   (ordered-constituent-ids : :list)
   (excluded-defeated-ids  : :list)
   (strategy               : :symbol)
   (reason                 : :symbol)
   (prefix-cone-id         : :t)
   (prefix-tokens-reused   : :fixnum)
   (delta-prefill-tokens   : :fixnum)
   (query-prefill-tokens   : :fixnum)
   (total-cone-tokens      : :fixnum)
   (total-corpus-tokens    : :integer)
   (kv-collapse-ratio      : :flonum)
   (pinned-stratum-anchors : :fixnum)
   (anchor-block-count     : :fixnum)
   (rope-phase-error       : :fixnum)
   (gdn-splice-error       : :fixnum)
   (fg-disk-read-bytes     : :integer)
   (extra-private-gpu-bytes : :integer)
   (stage-cap-bytes        : :integer)
   (stage-reuse-hits       : :fixnum)
   (transitive-defeats-total : :fixnum)
   (stale-rejects-delta    : :fixnum)
   (full-envelope-delta    : :fixnum)
   (active-uma-bytes       : :integer)
   (allocated-gpu-bytes    : :integer)
   (freed-gpu-bytes        : :integer)
   (speculative-gpu-bytes  : :integer)
   (compose-ms             : :flonum)
   (fg-disk-io-ms          : :flonum)
   (gpu-upload-ms          : :flonum)
   (delta-prefill-ms       : :flonum)
   (decode-ms              : :flonum)
   (generated-tokens       : :fixnum)
   (tok-per-sec            : :flonum)
   (reply-text             : :string))
  transparent: #t final: #t)

;; ============================================================================
;; 2. Pure Internal Helpers & Slab Mounting/Memoization (Sanctioned Ports Only)
;; ============================================================================

(def (%now-ms) => :flonum (* 1000.0 (host-clock-now-s)))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((r xs) (i 0))
      (when (pair? r) (s32vector-set! v i (:- (car r) :fixnum)) (lp (cdr r) (fx+ i 1))))
    v))

(def (%take-first (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? r)) (reverse acc) (lp (cdr r) (fx- k 1) (cons (car r) acc)))))

(def (%drop-first (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n))
    (if (or (fx<= k 0) (null? r)) r (lp (cdr r) (fx- k 1)))))

(def (%pipeline-global-layers (p : epistemic-unified-pipeline)) => :fixnum
  (let ((bk (epistemic-chat-certified-super32-bank (epistemic-unified-pipeline-chat-drv p))))
    (if (certified-super32-bank? bk)
      (vector-length (certified-super32-bank-layers (:- bk certified-super32-bank)))
      0)))

(def (%super32-full-count bk-opt) => :fixnum
  (if (not (certified-super32-bank? bk-opt))
    0
    (let* ((layers (certified-super32-bank-layers (:- bk-opt certified-super32-bank)))
           (n      (vector-length layers)))
      (let lp ((i 0) (fb 0))
        (if (fx>= i n)
          fb
          (lp (fx+ i 1)
              (fx+ fb (certified-super32-layer-slot-full-env-builds
                        (:- (vector-ref layers i) certified-super32-layer-slot)))))))))

(def (%seed-composed-drafters!
       (drv : epistemic-chat-driver) (tenant-id : :string)
       (cone-toks : :list) (full-tape : :list)) => :void
  (let* ((wsess (epistemic-chat-driver-wave-sess drv))
         (mb    (epistemic-wave-session-mb-pool wsess))
         (sd    (epistemic-wave-session-suffix-drv wsess))
         (ec    (epistemic-wave-session-epistemic-ctx-opt wsess))
         (s32   (%list->s32 full-tape)))
    (when (epistemic-context-wave-bridge? ec)
      (epistemic-context-bridge-seed-grounded-nodes!
        ec tenant-id (list (vector tenant-id #f #f cone-toks)) clear-prev?: #t))
    (when mb (mb-pool-reset! mb))
    (when sd (suffix-drafter-reset! sd))
    (pb-session-seed-tokens! wsess s32)
    (set! (epistemic-chat-driver-drafter-seeded? drv) #t)
    (void)))

(def (%kport-kv-root-opt kport)
  (and kport
       (let* ((st-f (.@ kport slab-stats))
              (st   (and (procedure? st-f) (st-f)))
              (pr   (and (list? st) (assq 'kv-root st))))
         (and pr (string? (cdr pr)) (cdr pr)))))

(def (%concat-cone-tokens (ws : three-tier-disk-uma-workspace) (ordered-ids : :list)) => :list
  (let ((etht (three-tier-disk-uma-workspace-entity-tokens-by-id ws)))
    (let lp ((rem ordered-ids) (acc (three-tier-disk-uma-workspace-spine-tokens ws)))
      (if (null? rem)
        acc
        (lp (cdr rem) (append acc (hash-ref etht (:- (car rem) :string) '())))))))

(def (%make-cone-identity
       (ws : three-tier-disk-uma-workspace) (cone-id : :string)
       (ordered-ids : :list) (cone-toks : :list)) => composed-cone-identity
  (make-composed-cone-identity
    cone-id
    (three-tier-disk-uma-workspace-model-digest ws)
    (three-tier-disk-uma-workspace-arch-fp ws)
    (three-tier-disk-uma-workspace-kv-dtype ws)
    (three-tier-disk-uma-workspace-tenant-id ws)
    (three-tier-disk-uma-workspace-graph-epoch ws)
    ordered-ids
    (ics-anchor-tokens-sha256-hex cone-toks)
    (three-tier-disk-uma-workspace-has-gdn? ws)
    (three-tier-disk-uma-workspace-expected-recur-bufs ws)))

(def (%build-stratum-specs
       (mws : multi-stratum-composition-workspace) (entity-ids : :list)) => :list
  (using (mw mws :- multi-stratum-composition-workspace)
    (let ((etht (three-tier-disk-uma-workspace-entity-tokens-by-id
                  (causal-fanout-workspace-base-ws mw.fanout-ws))))
      (map (lambda (eid)
             (let ((id (:- eid :string)))
               (make-stratum-composition-spec
                 id
                 (:- (hash-ref mw.stratum-ranks id 0) :fixnum)
                 (length (hash-ref etht id '()))
                 (:- (hash-ref mw.stratum-offsets id 0) :integer))))
           entity-ids))))

(def (%join-cone-worker! (mws : multi-stratum-composition-workspace)) => :void
  (using (mw mws :- multi-stratum-composition-workspace)
    (let ((th (atomic-box-swap! mw.cone-worker-box #f (memory-order acquire-release))))
      (when th
        (with-catch
          (lambda (_exn)
            (atomic-fxbox-fetch-add! +multi-stratum-worker-faults+ 1 (memory-order acquire-release))
            (void))
          (lambda () (host-thread-join! th) (void)))))
    (void)))

(def (%lookup-tier-slab-source
       (fw : causal-fanout-workspace) (cone-id : :string)
       (ordered-ids : :list) (cone-toks : :list))
  (let* ((ws    (causal-fanout-workspace-base-ws fw))
         (lru   (three-tier-disk-uma-workspace-lru-entries-by-id ws))
         (tsha  (ics-anchor-tokens-sha256-hex cone-toks))
         (ident (%make-cone-identity ws cone-id ordered-ids cone-toks))
         (t1    (hash-get lru cone-id)))
    (cond
      ((and (three-tier-uma-entry? t1)
            (string=? (three-tier-uma-entry-tokens-sha256 (:- t1 three-tier-uma-entry)) tsha))
       (values 'tier1-uma t1 0.0 ident))
      (else
       (let ((pe (fanout-pool-pop-entity! (causal-fanout-workspace-pool-box fw) cone-id)))
         (if (and (causal-fanout-pool-entry? pe)
                  (let ((f (causal-fanout-pool-entry-fence (:- pe causal-fanout-pool-entry))))
                    (and (fx= (causal-prefetch-fence-record-graph-epoch f)
                              (three-tier-disk-uma-workspace-graph-epoch ws))
                         (string=? (causal-prefetch-fence-record-tenant-id f)
                                   (three-tier-disk-uma-workspace-tenant-id ws))
                         (string=? (causal-prefetch-fence-record-tokens-sha256 f) tsha))))
           (values 'pool-host pe 0.0 ident)
           (let ((kport (three-tier-disk-uma-workspace-kv-slab-port ws)))
             (if (not kport)
               (values #f #f 0.0 #f)
               (let* ((td0 (%now-ms))
                      (raw ((.@ kport get-slab) (three-tier-workspace-make-slab-key ws cone-id tsha)))
                      (dio (flmax 0.0 (fl- (%now-ms) td0))))
                 (if (u8vector? raw)
                   (values 'tier2-disk raw dio ident)
                   (values #f #f dio #f)))))))))))

(def (%mount-verified-source!
       prog (topo : ics-gpu-topology) (drv : epistemic-chat-driver)
       (fw : causal-fanout-workspace) (src-kind : :symbol)
       src-obj (toks : :list) (tot-len-hint : :fixnum))
  (let ((len (length toks))
        (t0  (%now-ms)))
    (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
    (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
    (epistemic-chat-reset! drv)
    (cond
      ((eq? src-kind 'tier1-uma)
       (let* ((le  (:- src-obj three-tier-uma-entry))
              (ok? (ics-mount-physical-emmu-kv-bundle!
                     prog topo (three-tier-uma-entry-bundle le) 0 (fxmax 1 tot-len-hint))))
         (when ok?
           (gpu-prog-invalidate-emuu-kv-from! prog 0)
           (gpu-prog-set-pos! prog len))
         (values ok? (flmax 0.0 (fl- (%now-ms) t0)))))
      (else
       (let ((raw (if (eq? src-kind 'pool-host)
                    (causal-fanout-pool-entry-payload (:- src-obj causal-fanout-pool-entry))
                    (:- src-obj :u8vector))))
         (let-values (((ok? _tb)
                       (ics-direct-live-mount-emkv-single-cb!
                         prog topo (causal-fanout-workspace-stage-pool fw) raw toks)))
           (when ok?
             (set! (causal-fanout-workspace-direct-live-mounts-1cb fw)
               (fx+ (causal-fanout-workspace-direct-live-mounts-1cb fw) 1))
             (gpu-prog-set-pos! prog len))
           (values ok? (flmax 0.0 (fl- (%now-ms) t0)))))))))

(def (%memoize-composed-cone!
       prog (topo : ics-gpu-topology) (mws : multi-stratum-composition-workspace)
       (cone-id : :string) (ordered-ids : :list) (cone-toks : :list)
       (has-defeated? : :boolean)
       async-spill-hook: (async-spill-hook #f)) => :integer
  (using (mw mws :- multi-stratum-composition-workspace)
    (let* ((fw mw.fanout-ws) (ws (causal-fanout-workspace-base-ws fw))
           (elen (length cone-toks)) (tsha (ics-anchor-tokens-sha256-hex cone-toks))
           (clk (fx+ (three-tier-disk-uma-workspace-lru-clock ws) 1)))
      (set! (three-tier-disk-uma-workspace-lru-clock ws) clk)
      (let* ((bnd (ics-capture-physical-emmu-kv-bundle! prog topo 0 elen))
             (sbyt (physical-emmu-kv-bundle-total-bytes bnd)))
        (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
          (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
        (if (and (procedure? async-spill-hook) (not has-defeated?))
          (let* ((pay (ics-encode-physical-emmu-kv-bundle prog topo bnd cone-toks))
                 (fr  (ics-free-physical-emmu-kv-bundle! prog bnd)))
            (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
              (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fr))
            (hash-put! mw.composed-constituents cone-id ordered-ids)
            (async-spill-hook mw cone-id ordered-ids cone-toks tsha pay)
            0)
          (let ((ne (make-three-tier-uma-entry cone-id bnd cone-toks tsha sbyt clk #f)))
            (when (and (three-tier-disk-uma-workspace-write-through-disk? ws) (not has-defeated?))
              (when (three-tier-workspace-spill-entry-to-disk! prog topo ws ne)
                (set! mw.composed-disk-spills (fx+ mw.composed-disk-spills 1))))
            (hash-put! mw.composed-constituents cone-id ordered-ids)
            (if (and (causal-fanout-workspace-direct-live-zero-dup? fw)
                     (not (causal-fanout-workspace-retain-tier1-snapshot? fw))
                     (three-tier-uma-entry-spilled-disk? ne))
              (let ((fr (ics-free-physical-emmu-kv-bundle! prog bnd)))
                (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                  (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fr))
                0)
              (begin
                (hash-put! (three-tier-disk-uma-workspace-lru-entries-by-id ws) cone-id ne)
                (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                  (+ (three-tier-disk-uma-workspace-active-uma-bytes ws) sbyt))
                sbyt))))))))
