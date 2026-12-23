;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Credit-Conserved Symmetric Cluster Staging RX Rehydration & Zero-Copy `emmu-seq` Bridge
;;; (`server/actor-protocol/features/staging-transport/cluster-staging-rx-bridge.ss`).
;;; Pre-credit fail-closed UCAN/Law-3 admission, exact-once 4D credit conservation (`with-cleanup-fast`),
;;; chunked lease-held loopback RX (0 cross-thread 12T slot aliasing), and atomic `emmu-seq` rollback.
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, `final: #t` structs, `< 500` LOC.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects +staging-law3-risk-cap-mnats+)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
                 emmu-slab-arena emmu-slab-arena? emmu-slab-arena-bytes-per-block
                 emmu-arena-direct-read-capable? emmu-slab-release-batch!
                 emmu-seq emmu-seq? emmu-seq-arena emmu-seq-released?
                 emmu-seq-assemble-from-blocks emmu-seq-block-count
                 emmu-seq-read-blocks-batch! emmu-seq-borrow-read-blocks! emmu-seq-release-all!)
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/pd-handoff
        "./objects.ss" "./ensemble-wire-adapter.ss" "./pd-staging-handoff.ss"
        "./batch-stream.ss" "./batch-rx-stream.ss" "./federation-session.ss" "./cluster-staging-bridge.ss")

(export (struct-out cluster-staging-pd-rx-result) (struct-out cluster-staging-pd-relay-result)
        cluster-rehydrate-staging-pd-batch! cluster-relay-staging-pd-seq!)

(defstruct cluster-staging-pd-rx-result
  ((status : :symbol) (node-id : :t) (peer-did : :t) (dispatch-result : :t) (rx-receipt : :t)
   (assembled-seq : :t) (blocks-admitted : :fixnum) (blocks-deduped : :fixnum)
   (credit-acquired? : :boolean) (credit-released? : :boolean) (all-conserved? : :boolean))
  id: tao3k/kontinuum#cluster-staging-pd-rx-result final: #t)

(defstruct cluster-staging-pd-relay-result
  ((status : :symbol) (node-id : :t) (peer-did : :t) (tx-result : :t) (rx-result : :t)
   (decode-seq : :t) (blocks-relayed : :fixnum) (blocks-deduped : :fixnum)
   (doorbells-rung : :fixnum) (shannon-bytes-saved : :integer) (all-conserved? : :boolean))
  id: tao3k/kontinuum#cluster-staging-pd-relay-result final: #t)

;; Topology-derived power-of-two scratch & relay workbook pools (`0` hardcoded core/pool counts, `0` OS mutexes).
(def (%relay-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt)))) (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))
(def +relay-scratch-pool-cap+ (%relay-pow2-cap (fx* 16 (##current-vm-processor-count)) 64 1024))
(def +relay-scratch-pool-mask+ (fx- +relay-scratch-pool-cap+ 1))
(def +relay-wb-pool-cap+ (%relay-pow2-cap (fx* 2 (##current-vm-processor-count)) 8 128))
(def +relay-wb-pool-mask+ (fx- +relay-wb-pool-cap+ 1))
(def +relay-wb-max-cnt+ +staging-batch-max-wrs+)
(def (%make-padded-fxbox (init : :fixnum)) => AtomicFxBox
  (let* ((clw (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8)))
         (cell (##still-copy (make-vector clw init)))
         (b (##still-copy (make-atomic-fxbox init))))
    (##unchecked-structure-set! b cell 1 #f #f) (:- b AtomicFxBox)))
(def (%make-fxbox-vec (n : :fixnum)) => :vector
  (let ((v (make-vector n #f)))
    (let lp ((i 0)) (when (fx< i n) (vector-set! v i (%make-padded-fxbox 0)) (lp (fx+ i 1)))) v))
(def %relay-scratch-bufs (make-vector +relay-scratch-pool-cap+ #f))
(def %relay-scratch-busy (%make-fxbox-vec +relay-scratch-pool-cap+))
(defstruct relay-workbook
  ((slabs : :vector) (slots : :s32vector) (lens : :s32vector) (offs : :s32vector) (flens : :s32vector)
   (bids : :s32vector) (rel-af : AtomicFxBox))
  id: tao3k/kontinuum#relay-workbook final: #t)
(def (%new-relay-wb (n : :fixnum)) => relay-workbook
  (make-relay-workbook
    (make-vector n #f) (make-s32vector n -1) (make-s32vector n 0) (make-s32vector n -1) (make-s32vector n 0)
    (make-s32vector n -1) (%make-padded-fxbox 0)))
(def %relay-wb-bufs
  (let ((v (make-vector +relay-wb-pool-cap+ #f)))
    (let lp ((i 0)) (when (fx< i +relay-wb-pool-cap+) (vector-set! v i (%new-relay-wb +relay-wb-max-cnt+)) (lp (fx+ i 1))))
    v))
(def %relay-wb-busy (%make-fxbox-vec +relay-wb-pool-cap+))

(def (%acquire-relay-wb! (cnt : :fixnum))
  (if (##fx> cnt +relay-wb-max-cnt+)
    (values (%new-relay-wb cnt) -1)
    (let ((start (##fxand (:- (eq?-hash (current-thread)) :fixnum) +relay-wb-pool-mask+)))
      (let scan ((step 0))
        (if (##fx>= step +relay-wb-pool-cap+)
          (values (%new-relay-wb cnt) -1)
          (let* ((idx (##fxand (##fx+ start step) +relay-wb-pool-mask+))
                 (bf  (:- (##vector-ref %relay-wb-busy idx) AtomicFxBox)))
            (if (fx= (atomic-fxbox-compare-and-swap! bf 0 1 (memory-order acquire-release)) 0)
              (values (:- (##vector-ref %relay-wb-bufs idx) relay-workbook) idx)
              (scan (##fx+ step 1)))))))))

(def (%release-relay-wb! (wslot : :fixnum)) => :void
  (when (and (##fx>= wslot 0) (##fx< wslot +relay-wb-pool-cap+))
    (atomic-fxbox-set! (:- (##vector-ref %relay-wb-busy wslot) AtomicFxBox) 0 (memory-order release)))
  (void))

(def (%relay-acquire-scratch-into! (slabs : :vector) (slots : :s32vector) (count : :fixnum) (bpb : :fixnum)) => :void
  (let ((base (##fxand (##fx* (:- (eq?-hash (current-thread)) :fixnum) 17) +relay-scratch-pool-mask+)))
    (let lp ((i 0))
      (when (##fx< i count)
        (s32vector-set! slots i -1)
        (let scan ((step 0))
          (if (##fx>= step +relay-scratch-pool-cap+)
            (##vector-set! slabs i (make-u8vector bpb 0))
            (let* ((s  (##fxand (##fx+ base step i) +relay-scratch-pool-mask+))
                   (bf (:- (##vector-ref %relay-scratch-busy s) AtomicFxBox)))
              (if (fx= (atomic-fxbox-compare-and-swap! bf 0 1 (memory-order acquire-release)) 0)
                (let ((cur (##vector-ref %relay-scratch-bufs s)))
                  (if (and (u8vector? cur) (fx= (u8vector-length (:- cur :u8vector)) bpb))
                    (begin (##vector-set! slabs i cur) (s32vector-set! slots i s))
                    (let ((nb (make-u8vector bpb 0)))
                      (##vector-set! %relay-scratch-bufs s nb)
                      (##vector-set! slabs i nb) (s32vector-set! slots i s))))
                (scan (##fx+ step 1))))))
        (lp (##fx+ i 1)))))
  (void))

(def (%relay-release-scratch-vec! (slabs : :vector) (slots : :s32vector) (count : :fixnum)) => :void
  (let lp ((i 0))
    (when (##fx< i count)
      (##vector-set! slabs i #f)
      (let ((s (s32vector-ref slots i)))
        (when (and (##fx>= s 0) (##fx< s +relay-scratch-pool-cap+))
          (atomic-fxbox-set! (:- (##vector-ref %relay-scratch-busy s) AtomicFxBox) 0 (memory-order release))
          (s32vector-set! slots i -1)))
      (lp (##fx+ i 1))))
  (void))

(def (%verify-fast-ring-meta? (offs : :s32vector) (flens : :s32vector) (n : :fixnum)) => :boolean
  (let lp ((i 0))
    (cond
      ((##fx>= i n) #t)
      ((and (##fx>= (s32vector-ref offs i) 0) (##fx> (s32vector-ref flens i) 0)) (lp (##fx+ i 1)))
      (else #f))))

(def (%rx-role-compatible? (cs : cluster-state) (node-id : :string)) => :boolean
  (let ((r (cluster-worker-role cs node-id))) (or (eq? r 'decode) (eq? r 'hybrid))))
(def (%rx-worker-eff-did (w : cluster-worker)) => :string
  (let ((d (cluster-worker-did w))) (if (and (string? d) (fx> (string-length d) 0)) d (cluster-worker-node-id w))))

(def (%rx-merge-warm-hashes! (cs : cluster-state) (node-id : :string) (added : :list)) => :void
  (when (pair? added)
    (let* ((cur (cluster-worker-warm-blocks cs node-id))
           (ht  (make-hash-table)))
      (for-each (lambda (h) (hash-put! ht h #t)) cur)
      (let lp ((xs added) (acc (reverse cur)))
        (if (null? xs)
          (cluster-set-worker-warm-blocks! cs node-id (reverse acc))
          (let ((h (car xs)))
            (if (hash-get ht h)
              (lp (cdr xs) acc)
              (begin (hash-put! ht h #t) (lp (cdr xs) (cons h acc)))))))))
  (void))

(def (%make-rx-credit-release-once!
       (ledger : credit-ledger)
       (w : cluster-worker)
       (lease : credit-lease)
       (counter-af : AtomicFxBox)) => :procedure
  (let ((rel-af (make-atomic-fxbox 0)))
    (lambda ()
      (when (fx= (atomic-fxbox-compare-and-swap! rel-af 0 1 (memory-order acquire-release)) 0)
        (atomic-fxbox-fetch-add! (cluster-worker-inflight-b w) -1 (memory-order acquire-release))
        (credit-lease-release! ledger lease)
        (atomic-fxbox-fetch-add! counter-af 1 (memory-order acquire-release)))
      (void))))

(def (%select-rx-worker
       (cs : cluster-state)
       (fs : staging-federation-session)
       (target-node-id : :t)
       (require-0ulp? : :boolean))
  (let ((ce (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire)))
        (ws (cluster-state-workers-atomic cs)))
    (if (and (string? target-node-id) (fx> (string-length target-node-id) 0))
      (let ((cand (find-worker-by-id ws target-node-id)))
        (and (cluster-worker? cand)
             (worker-admitted? ce require-0ulp? (:- cand cluster-worker))
             (%rx-role-compatible? cs target-node-id)
             (federation-peer-authenticated? fs (%rx-worker-eff-did (:- cand cluster-worker)))
             cand))
      (let lp ((rest ws))
        (if (null? rest)
          #f
          (let* ((w   (:- (car rest) cluster-worker))
                 (nid (cluster-worker-node-id w)))
            (if (and (worker-admitted? ce require-0ulp? w)
                     (%rx-role-compatible? cs nid)
                     (federation-peer-authenticated? fs (%rx-worker-eff-did w)))
              w
              (lp (cdr rest)))))))))

(def (%clear-slab-ids! (sids : :s32vector) (n : :fixnum)) => :void
  (let ((lim (fxmin n (s32vector-length sids))))
    (let lp ((i 0)) (when (##fx< i lim) (s32vector-set! sids i -1) (lp (##fx+ i 1))))) (void))

;; Zero-alloc dense fast path when `sids[0..tot-1]` already contains strictly `expected == tot` valid IDs.
(def (%compact-committed-slab-ids (sids : :s32vector) (tot : :fixnum) (expected : :fixnum))
  (let ((lim (fxmin tot (s32vector-length sids))))
    (if (and (##fx= lim expected)
             (let chk ((i 0))
               (if (##fx>= i lim) #t
                 (if (##fx>= (s32vector-ref sids i) 0) (chk (##fx+ i 1)) #f))))
      (values sids expected)
      (let ((dense (make-s32vector expected -1)) (out 0))
        (let lp ((i 0))
          (when (##fx< i lim)
            (let ((bid (s32vector-ref sids i)))
              (when (##fx>= bid 0)
                (when (##fx< out expected) (s32vector-set! dense out bid))
                (set! out (##fx+ out 1))))
            (lp (##fx+ i 1))))
        (values dense out)))))

;; Atomic zero-copy `emmu-seq` assembly from newly committed Plane-A slabs with fail-closed rollback.
(def (%assemble-rehydrated-seq!
       (fs : staging-federation-session) (wdid : :string) (arena : :t)
       (rx : staging-batch-rx-receipt) (base-st : :symbol) (max-seq-blocks : :t) (on-after-assemble : :t))
  (let ((admitted (staging-batch-rx-receipt-blocks-admitted rx))
        (tot (staging-batch-rx-receipt-blocks-total rx)) (sids (staging-batch-rx-receipt-slab-ids rx)))
    (cond
      ((fx<= admitted 0) (values base-st #f))
      ((not (emmu-slab-arena? arena)) (values 'fail-closed-seq-assembly #f))
      (else
       (let-values (((dense dense-n) (%compact-committed-slab-ids sids tot admitted)))
         (let ((eff-max (if (fixnum? max-seq-blocks) max-seq-blocks admitted)))
           (if (or (not (fx= dense-n admitted)) (fx<= eff-max 0) (fx< eff-max admitted))
             (begin (emmu-slab-release-batch! arena dense admitted 0) (%clear-slab-ids! sids tot) (values 'fail-closed-seq-assembly #f))
             (let ((seq (emmu-seq-assemble-from-blocks arena eff-max dense admitted)))
               (cond
                 ((not (emmu-seq? seq)) (%clear-slab-ids! sids tot) (values 'fail-closed-seq-assembly #f))
                 ((not (fx= (emmu-seq-block-count seq) admitted))
                  (emmu-seq-release-all! seq) (%clear-slab-ids! sids tot) (values 'fail-closed-seq-assembly #f))
                 (else
                  (when (procedure? on-after-assemble) (on-after-assemble seq))
                  (if (federation-peer-authenticated? fs wdid) (values base-st seq)
                    (begin (emmu-seq-release-all! seq) (%clear-slab-ids! sids tot) (values 'fail-closed-revoked-midflight #f)))))))))))))

;; Credit-conserved pre-authenticated Decode-side batch RX rehydration & optional zero-copy `emmu-seq` assembly.
(def (cluster-rehydrate-staging-pd-batch!
       (cs : cluster-state) (req-id : :string) need-decode (arena : :t) (frames-or-offs : :t) (offs-or-lens : :t := #f)
       target-node-id: (target-node-id : :t := #f) count: (count-opt : :fixnum := -1) dst-slabs: (dst-slabs-opt : :t := #f)
       risk-cap-mnats: (risk-cap-mnats : :integer := +staging-law3-risk-cap-mnats+) dedup?: (dedup? : :boolean := #t)
       chunk-cap: (chunk-cap : :fixnum := +staging-rx-batch-max-frames+) assemble-seq?: (assemble-seq? : :boolean := #f)
       max-seq-blocks: (max-seq-blocks : :t := #f) prompt-hashes: (prompt-hashes : :list := '())
       require-0ulp?: (require-0ulp? : :boolean := #f) priority: (priority : :fixnum := 10)
       on-before-fence: (on-before-fence : :t := #f) on-after-assemble: (on-after-assemble : :t := #f))
  => cluster-staging-pd-rx-result
  (let ((fsess (cluster-staging-federation-session cs)) (ledger (cluster-credit-ledger cs)))
    (cond
      ((not (staging-federation-session? fsess))
       (make-cluster-staging-pd-rx-result 'fail-closed-no-federation #f #f #f #f #f 0 0 #f #f (credit-ledger-all-conserved? ledger)))
      ((or (< risk-cap-mnats 0) (> risk-cap-mnats +staging-law3-risk-cap-mnats+))
       (make-cluster-staging-pd-rx-result 'fail-closed-law3 target-node-id #f #f #f #f 0 0 #f #f (credit-ledger-all-conserved? ledger)))
      (else
       (let* ((fs (:- fsess staging-federation-session)) (w (%select-rx-worker cs fs target-node-id require-0ulp?)))
         (if (not (cluster-worker? w))
           (make-cluster-staging-pd-rx-result 'fail-closed-unauthenticated target-node-id #f #f #f #f 0 0 #f #f (credit-ledger-all-conserved? ledger))
           (let* ((wk (:- w cluster-worker)) (nid (cluster-worker-node-id wk)) (wdid (%rx-worker-eff-did wk)))
             (let-values (((lease _hibs)
                           (credit-lease-acquire! ledger nid (string-append req-id ":staging-pd-rx")
                             (alist->stock-4d need-decode) priority: priority auto-hibernate?: #t)))
               (if (not (credit-lease? lease))
                 (make-cluster-staging-pd-rx-result 'fail-closed-credit-unavailable nid wdid #f #f #f 0 0 #f #f (credit-ledger-all-conserved? ledger))
                 (let* ((rel-cnt-af (make-atomic-fxbox 0))
                        (release!   (%make-rx-credit-release-once! ledger wk (:- lease credit-lease) rel-cnt-af)))
                   (atomic-fxbox-fetch-add! (cluster-worker-inflight-b wk) 1 (memory-order acquire-release))
                   (with-cleanup-fast (release!)
                     (let* ((fres     (federation-authenticated-pd-batch-rehydrate!
                                        fs wdid arena frames-or-offs offs-or-lens
                                        count: count-opt dst-slabs: dst-slabs-opt risk-cap-mnats: risk-cap-mnats
                                        dedup?: dedup? chunk-cap: chunk-cap on-before-fence: on-before-fence))
                            (fst      (staging-federation-dispatch-result-status fres))
                            (rx       (staging-federation-dispatch-result-backend-result fres))
                            (has-rx?  (staging-batch-rx-receipt? rx))
                            (ok-rx?   (and has-rx? (or (eq? fst 'ok-rehydrated) (eq? fst 'ok-deduped))))
                            (admitted (if has-rx? (staging-batch-rx-receipt-blocks-admitted (:- rx staging-batch-rx-receipt)) 0))
                            (deduped  (if has-rx? (staging-batch-rx-receipt-blocks-deduped (:- rx staging-batch-rx-receipt)) 0)))
                       (let-values (((final-st seq-opt)
                                     (if (and ok-rx? assemble-seq?)
                                       (%assemble-rehydrated-seq! fs wdid arena (:- rx staging-batch-rx-receipt) fst max-seq-blocks on-after-assemble)
                                       (values fst #f))))
                         (let ((ok? (or (eq? final-st 'ok-rehydrated) (eq? final-st 'ok-deduped))))
                           (release!)
                           (when ok?
                             (atomic-fxbox-fetch-add! (cluster-worker-served-b wk) 1 (memory-order relaxed))
                             (%rx-merge-warm-hashes! cs nid prompt-hashes))
                           (make-cluster-staging-pd-rx-result
                             final-st nid wdid fres rx seq-opt
                             (if ok? admitted 0)
                             (if ok? deduped 0)
                             #t (fx= (atomic-fxbox-ref rel-cnt-af (memory-order acquire)) 1)
                             (credit-ledger-all-conserved? ledger))))))))))))))))

;; End-to-end single-lease 4D credit-conserved Arena-to-Arena Prefill `emmu-seq` ->
;; 32:1 Tri-Backend Staging TX -> SMP RX -> zero-copy Decode `emmu-seq` relay.
;; Eliminates split-lease TX/RX TOCTOU orphan frames (0 ring posts without Decode credit).
(def (cluster-relay-staging-pd-seq!
       (cs : cluster-state) (req-id : :string) need-decode
       (prefill-seq : :t) (decode-arena : :t)
       (block-idx-base : :fixnum) (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       start-idx: (start-idx : :fixnum := 0) block-count: (block-count-opt : :fixnum := -1)
       target-node-id: (target-node-id : :t := #f) max-seq-blocks: (max-seq-blocks : :t := #f)
       dedup?: (dedup? : :boolean := #t) prompt-hashes: (prompt-hashes : :list := '())
       require-0ulp?: (require-0ulp? : :boolean := #f) priority: (priority : :fixnum := 10)
       flops: (flops : :integer := 1000) latency-us: (latency-us : :flonum := 10.0)
       achieved-gb-s: (achieved-gb-s : :flonum := 135.0)
       max-batch-wrs: (max-batch-wrs : :fixnum := +staging-batch-max-wrs+)
       on-before-fence: (on-before-fence : :t := #f) on-after-assemble: (on-after-assemble : :t := #f))
  => cluster-staging-pd-relay-result
  (let ((fsess  (cluster-staging-federation-session cs))
        (ledger (cluster-credit-ledger cs)))
    (cond
      ((not (staging-federation-session? fsess))
       (make-cluster-staging-pd-relay-result 'fail-closed-no-federation #f #f #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger)))
      ((or (< risk-mnats 0) (> risk-mnats +staging-law3-risk-cap-mnats+))
       (make-cluster-staging-pd-relay-result 'fail-closed-law3 target-node-id #f #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger)))
      ((or (not (emmu-seq? prefill-seq)) (emmu-seq-released? prefill-seq) (not (emmu-slab-arena? decode-arena)) (fx< start-idx 0))
       (make-cluster-staging-pd-relay-result 'fail-closed-invalid-seq target-node-id #f #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger)))
      (else
       (let* ((pseq   (:- prefill-seq emmu-seq)) (parena (emmu-seq-arena pseq)) (darena (:- decode-arena emmu-slab-arena))
              (pbpb   (emmu-slab-arena-bytes-per-block parena)) (dbpb (emmu-slab-arena-bytes-per-block darena))
              (pblks  (emmu-seq-block-count pseq)) (cnt (if (fx>= block-count-opt 0) block-count-opt (fx- pblks start-idx))))
         (cond
           ((not (fx= pbpb dbpb))
            (make-cluster-staging-pd-relay-result 'fail-closed-block-size-mismatch target-node-id #f #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger)))
           ((or (fx<= cnt 0) (fx> (fx+ start-idx cnt) pblks))
            (make-cluster-staging-pd-relay-result 'fail-closed-invalid-seq target-node-id #f #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger)))
           (else
            (let* ((fs (:- fsess staging-federation-session))
                   (w  (%select-rx-worker cs fs target-node-id require-0ulp?)))
              (if (not (cluster-worker? w))
                (make-cluster-staging-pd-relay-result 'fail-closed-unauthenticated target-node-id #f #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger))
                (let* ((wk   (:- w cluster-worker)) (nid (cluster-worker-node-id wk)) (wdid (%rx-worker-eff-did wk)))
                  ;; Single end-to-end 4D credit lease acquired BEFORE Prefill read, TX ring post, or RX rehydration.
                  (let-values (((lease _hibs)
                                (credit-lease-acquire!
                                  ledger nid req-id
                                  (alist->stock-4d need-decode) priority: priority auto-hibernate?: #t)))
                    (if (not (credit-lease? lease))
                      (make-cluster-staging-pd-relay-result 'fail-closed-credit-unavailable nid wdid #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger))
                      (let-values (((wb wslot) (%acquire-relay-wb! cnt)))
                        (let* ((rel-af   (relay-workbook-rel-af wb))
                               (lobj     (:- lease credit-lease))
                               (release! (lambda ()
                                           (when (##fx= (atomic-fxbox-compare-and-swap! rel-af 0 1 (memory-order acquire-release)) 0)
                                             (atomic-fxbox-fetch-add! (cluster-worker-inflight-b wk) -1 (memory-order acquire-release))
                                             (credit-lease-release! ledger lobj))
                                           (void))))
                          (atomic-fxbox-set! rel-af 0 (memory-order release))
                          (atomic-fxbox-fetch-add! (cluster-worker-inflight-b wk) 1 (memory-order acquire-release))
                          (let ((slabs (relay-workbook-slabs wb)) (slots (relay-workbook-slots wb))
                                (lens  (relay-workbook-lens wb))  (offs  (relay-workbook-offs wb))
                                (flens (relay-workbook-flens wb)) (bids  (relay-workbook-bids wb)))
                            (let init ((i 0))
                              (when (##fx< i cnt)
                                (s32vector-set! slots i -1) (s32vector-set! lens i pbpb)
                                (s32vector-set! offs i -1) (s32vector-set! flens i 0)
                                (init (##fx+ i 1))))
                            (with-cleanup-fast
                              (begin (release!) (%relay-release-scratch-vec! slabs slots cnt) (%release-relay-wb! wslot))
                              ;; Lease-held chunked loopback RX: reads each TX chunk BEFORE TX releases its ring slots!
                              (let* ((sep       (staging-ensemble-wire-transport-staging-ep
                                                  (pd-staging-handoff-coordinator-transport
                                                    (staging-federation-session-coordinator fs))))
                                     (rx-sids   #f) (rx-strms #f) (rx-bidxs #f) (rx-single #f)
                                     (rx-adm    0) (rx-ded 0) (rx-wire 0) (rx-dec 0) (rx-chunks 0) (rx-fail #f)
                                     (rb-rx!    (lambda ()
                                                  (cond
                                                    ((staging-batch-rx-receipt? rx-single)
                                                     (let ((s (staging-batch-rx-receipt-slab-ids (:- rx-single staging-batch-rx-receipt))))
                                                       (emmu-slab-release-batch! darena s (s32vector-length s) 0) (%clear-slab-ids! s (s32vector-length s)))
                                                     (set! rx-single #f))
                                                    ((s32vector? rx-sids)
                                                     (emmu-slab-release-batch! darena (:- rx-sids :s32vector) cnt 0)
                                                     (%clear-slab-ids! (:- rx-sids :s32vector) cnt)))))
                                     (on-chunk! (lambda (cbase clen coffs cflens)
                                                  (let* ((rx  (staging-rx-rehydrate-from-endpoint-batch!
                                                                sep darena coffs cflens clen #f +staging-law3-risk-cap-mnats+ dedup? clen))
                                                         (rst (staging-batch-rx-receipt-status rx)))
                                                    (if (not (or (eq? rst 'ok-rehydrated) (eq? rst 'ok-deduped)))
                                                      (begin (set! rx-fail rst) #f)
                                                      (begin
                                                        (set! rx-chunks (##fx+ rx-chunks 1))
                                                        (set! rx-adm (##fx+ rx-adm (staging-batch-rx-receipt-blocks-admitted rx)))
                                                        (set! rx-ded (##fx+ rx-ded (staging-batch-rx-receipt-blocks-deduped rx)))
                                                        (set! rx-wire (##fx+ rx-wire (staging-batch-rx-receipt-wire-bytes-total rx)))
                                                        (set! rx-dec (##fx+ rx-dec (staging-batch-rx-receipt-decoded-bytes-total rx)))
                                                        (if (and (##fx= cbase 0) (##fx= clen cnt))
                                                          (set! rx-single rx)
                                                          (begin
                                                            (when (not (s32vector? rx-sids))
                                                              (set! rx-sids (make-s32vector cnt -1))
                                                              (set! rx-strms (make-s32vector cnt 0))
                                                              (set! rx-bidxs (make-s32vector cnt 0)))
                                                            (let ((cs (staging-batch-rx-receipt-slab-ids rx))
                                                                  (st (staging-batch-rx-receipt-stream-ids rx))
                                                                  (bi (staging-batch-rx-receipt-block-indices rx)))
                                                              (let cp ((j 0))
                                                                (when (##fx< j clen)
                                                                  (s32vector-set! (:- rx-sids :s32vector) (##fx+ cbase j) (s32vector-ref cs j))
                                                                  (s32vector-set! (:- rx-strms :s32vector) (##fx+ cbase j) (s32vector-ref st j))
                                                                  (s32vector-set! (:- rx-bidxs :s32vector) (##fx+ cbase j) (s32vector-ref bi j))
                                                                  (cp (##fx+ j 1)))))))
                                                        #t))))))
                                (with-cleanup-fast (rb-rx!)
                                  (let* ((direct-tx
                                          (if (emmu-arena-direct-read-capable? parena)
                                            (emmu-seq-borrow-read-blocks!
                                              pseq start-idx cnt bids
                                              (lambda (backing boff bpb bvec n verify-fn)
                                                (let fill ((i 0))
                                                  (when (##fx< i n)
                                                    (##vector-set! slabs i backing)
                                                    (s32vector-set! lens i (##fx+ boff (##fx* (s32vector-ref bvec i) bpb)))
                                                    (fill (##fx+ i 1))))
                                                (federation-authenticated-pd-batch-dispatch!
                                                  fs wdid nid block-idx-base slabs
                                                  raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                                                  flops: flops latency-us: latency-us achieved-gb-s: achieved-gb-s
                                                  max-batch-wrs: max-batch-wrs count: n collect-receipts?: #f
                                                  out-offs: offs out-flens: flens src-offs: lens src-len: bpb
                                                  post-encode-verify-fn: verify-fn on-fast-chunk-ready: on-chunk!)))
                                            -2))
                                         (ftx
                                          (if (and (staging-federation-dispatch-result? direct-tx)
                                                   (not (eq? (staging-federation-dispatch-result-status (:- direct-tx staging-federation-dispatch-result))
                                                             'fail-closed-seqlock-retry)))
                                            (:- direct-tx staging-federation-dispatch-result)
                                            (if (and (fixnum? direct-tx) (fx= direct-tx -1)) #f
                                              (begin
                                                (rb-rx!) (set! rx-adm 0) (set! rx-ded 0) (set! rx-wire 0) (set! rx-dec 0) (set! rx-chunks 0) (set! rx-fail #f)
                                                (let rst ((i 0)) (when (##fx< i cnt) (s32vector-set! lens i pbpb) (s32vector-set! offs i -1) (s32vector-set! flens i 0) (rst (##fx+ i 1))))
                                                (%relay-acquire-scratch-into! slabs slots cnt pbpb)
                                                (and (fx= (emmu-seq-read-blocks-batch! pseq start-idx cnt slabs lens) cnt)
                                                     (federation-authenticated-pd-batch-dispatch!
                                                       fs wdid nid block-idx-base slabs
                                                       raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                                                       flops: flops latency-us: latency-us achieved-gb-s: achieved-gb-s
                                                       max-batch-wrs: max-batch-wrs count: cnt collect-receipts?: #f
                                                       out-offs: offs out-flens: flens on-fast-chunk-ready: on-chunk!)))))))
                                    (if (not (staging-federation-dispatch-result? ftx))
                                      (begin (rb-rx!) (release!)
                                        (make-cluster-staging-pd-relay-result 'fail-closed-prefill-read nid wdid #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger)))
                                      (let* ((ftx-s (staging-federation-dispatch-result-status (:- ftx staging-federation-dispatch-result)))
                                             (br0   (staging-federation-dispatch-result-backend-result (:- ftx staging-federation-dispatch-result)))
                                             (has?  (staging-batch-tx-receipt? br0))
                                             (br    (and has? (:- br0 staging-batch-tx-receipt)))
                                             (tx-st (cond ((and has? (eq? ftx-s 'ok)) (staging-batch-tx-receipt-status br))
                                                          ((and has? (eq? ftx-s 'ok-ip-escape)) 'ok-ip-escape) (else ftx-s)))
                                             (dbell (if has? (staging-batch-tx-receipt-doorbells-rung br) 0))
                                             (wrs   (if has? (staging-batch-tx-receipt-wrs-posted br) 0))
                                             (saved (if has? (staging-batch-tx-receipt-shannon-bytes-saved br) 0)))
                                        (if (or rx-fail (not (and (eq? tx-st 'ok-chained-fast) (%verify-fast-ring-meta? offs flens cnt) (##fx> rx-chunks 0))))
                                          (begin (rb-rx!) (release!)
                                            (let* ((cons? (credit-ledger-all-conserved? ledger))
                                                   (rel?  (fx= (atomic-fxbox-ref rel-af (memory-order acquire)) 1))
                                                   (txr   (make-cluster-staging-pd-batch-result tx-st nid wdid br0 dbell wrs saved #t rel? cons?)))
                                              (make-cluster-staging-pd-relay-result
                                                (cond (rx-fail rx-fail) ((eq? tx-st 'ok-chained-fast) 'fail-closed-tx-offset-unavailable) (else tx-st))
                                                nid wdid txr #f #f 0 0 dbell saved cons?)))
                                          (let* ((rx0    (if (staging-batch-rx-receipt? rx-single) (:- rx-single staging-batch-rx-receipt)
                                                           (make-staging-batch-rx-receipt (if (##fx> rx-adm 0) 'ok-rehydrated 'ok-deduped)
                                                             cnt rx-adm rx-ded 0 rx-wire rx-dec (:- rx-sids :s32vector) (:- rx-strms :s32vector) (:- rx-bidxs :s32vector))))
                                                 (base-s (staging-batch-rx-receipt-status rx0)))
                                            (when (procedure? on-before-fence) (on-before-fence rx0))
                                            (if (not (federation-peer-authenticated? fs wdid))
                                              (begin (rb-rx!) (release!)
                                                (let* ((cons? (credit-ledger-all-conserved? ledger))
                                                       (rel?  (fx= (atomic-fxbox-ref rel-af (memory-order acquire)) 1))
                                                       (txr   (make-cluster-staging-pd-batch-result tx-st nid wdid br0 dbell wrs saved #t rel? cons?))
                                                       (rxr   (make-cluster-staging-pd-rx-result 'fail-closed-revoked-midflight nid wdid #f rx0 #f 0 0 #t rel? cons?)))
                                                  (make-cluster-staging-pd-relay-result 'fail-closed-revoked-midflight nid wdid txr rxr #f 0 0 dbell saved cons?)))
                                              (let-values (((rx-st dseq)
                                                            (%assemble-rehydrated-seq! fs wdid darena rx0 base-s max-seq-blocks on-after-assemble)))
                                                (let ((ok? (or (eq? rx-st 'ok-rehydrated) (eq? rx-st 'ok-deduped))))
                                                  (if ok? (begin (set! rx-single #f) (set! rx-sids #f)) (rb-rx!))
                                                  (release!)
                                                  (when ok?
                                                    (atomic-fxbox-fetch-add! (cluster-worker-served-b wk) 1 (memory-order relaxed))
                                                    (%rx-merge-warm-hashes! cs nid prompt-hashes))
                                                  (let* ((cons? (credit-ledger-all-conserved? ledger))
                                                         (rel?  (fx= (atomic-fxbox-ref rel-af (memory-order acquire)) 1))
                                                         (adm   (if ok? rx-adm 0)) (ded (if ok? rx-ded 0))
                                                         (txr   (make-cluster-staging-pd-batch-result tx-st nid wdid br0 dbell wrs saved #t rel? cons?))
                                                         (rxr   (make-cluster-staging-pd-rx-result rx-st nid wdid #f rx0 dseq adm ded #t rel? cons?))
                                                         (fst   (cond ((eq? rx-st 'ok-rehydrated) 'ok-relayed)
                                                                      ((eq? rx-st 'ok-deduped) 'ok-deduped) (else rx-st))))
                                                    (make-cluster-staging-pd-relay-result
                                                      fst nid wdid txr rxr dseq adm ded dbell saved cons?))))))))))))))))))))))))))))
