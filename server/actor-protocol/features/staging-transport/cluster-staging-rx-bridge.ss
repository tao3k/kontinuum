;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Credit-Conserved Symmetric Cluster Staging RX Rehydration & Zero-Copy `emmu-seq` Assembly Bridge
;;; (`server/actor-protocol/features/staging-transport/cluster-staging-rx-bridge.ss`).
;;;
;;; Dual of `cluster-staging-bridge.ss` for Decode-side Plane-A EMUU-KV rehydration:
;;;   1. Pre-Credit Fail-Closed Admission (`0` credit churn, `0` ring reads, `0` Plane-A touch):
;;;      validates federation session, Law-3 risk cap (`<= 105 mnats`), worker epoch/0-ULP/role,
;;;      and live UCAN authentication BEFORE acquiring any 4D `credit-ledger` lease.
;;;   2. Linearizable Exact-Once 4D Credit + Inflight Conservation (`with-cleanup-fast` +
;;;      1-bit CAS guard, ZERO `try/finally`/`dynamic-wind`): every acquired credit lease is
;;;      released strictly once (`all-conserved? == #t`).
;;;   3. Atomic Zero-Copy `emmu-seq` Assembly & Rollback: when `assemble-seq?: #t`, transfers
;;;      ownership of newly committed Plane-A slab IDs directly into a live `emmu-seq` via
;;;      `emmu-seq-assemble-from-blocks` (ZERO byte copy); on capacity mismatch, assembly failure,
;;;      or post-assembly mid-flight UCAN revocation, rolls back every committed Plane-A slab
;;;      atomically (`0` leaked slabs, `0` leaked credits).
;;;
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, `final: #t` structs, `< 260` LOC.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-law3-risk-cap-mnats+)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
                 emmu-slab-arena
                 emmu-slab-arena?
                 emmu-slab-arena-bytes-per-block
                 emmu-slab-release-batch!
                 emmu-seq
                 emmu-seq?
                 emmu-seq-arena
                 emmu-seq-released?
                 emmu-seq-assemble-from-blocks
                 emmu-seq-block-count
                 emmu-seq-read-blocks-batch!
                 emmu-seq-release-all!)
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/pd-handoff
        "./objects.ss"
        "./batch-stream.ss"
        "./batch-rx-stream.ss"
        "./federation-session.ss"
        "./cluster-staging-bridge.ss")

(export
  (struct-out cluster-staging-pd-rx-result)
  (struct-out cluster-staging-pd-relay-result)
  cluster-rehydrate-staging-pd-batch!
  cluster-relay-staging-pd-seq!)

(defstruct cluster-staging-pd-rx-result
  ((status           : :symbol)  ; 'ok-rehydrated | 'ok-deduped | 'fail-closed-*
   (node-id          : :t)
   (peer-did         : :t)
   (dispatch-result  : :t)       ; `staging-federation-dispatch-result` or `#f`
   (rx-receipt       : :t)       ; `staging-batch-rx-receipt` or `#f`
   (assembled-seq    : :t)       ; `emmu-seq` (owning committed slabs) or `#f`
   (blocks-admitted  : :fixnum)
   (blocks-deduped   : :fixnum)
   (credit-acquired? : :boolean)
   (credit-released? : :boolean)
   (all-conserved?   : :boolean))
  id: tao3k/kontinuum#cluster-staging-pd-rx-result
  final: #t)

(defstruct cluster-staging-pd-relay-result
  ((status              : :symbol)  ; 'ok-relayed | 'ok-deduped | 'fail-closed-*
   (node-id             : :t)
   (peer-did            : :t)
   (tx-result           : :t)       ; `cluster-staging-pd-batch-result` or `#f`
   (rx-result           : :t)       ; `cluster-staging-pd-rx-result` or `#f`
   (decode-seq          : :t)       ; live zero-copy Decode `emmu-seq` or `#f`
   (blocks-relayed      : :fixnum)
   (blocks-deduped      : :fixnum)
   (doorbells-rung      : :fixnum)
   (shannon-bytes-saved : :integer)
   (all-conserved?      : :boolean))
  id: tao3k/kontinuum#cluster-staging-pd-relay-result
  final: #t)

;; Lock-free 64-slot scratch pool for Prefill `emmu-seq` slab extraction (`0` OS mutexes).
(def +relay-scratch-pool-cap+ 64)
(def %relay-scratch-bufs (make-vector +relay-scratch-pool-cap+ #f))
(def %relay-scratch-busy
  (let ((v (make-vector +relay-scratch-pool-cap+ #f)))
    (let lp ((i 0))
      (when (fx< i +relay-scratch-pool-cap+)
        (vector-set! v i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    v))

(def (%relay-acquire-scratch-vec! (count : :fixnum) (bpb : :fixnum))
  (let ((slabs (make-vector count #f))
        (slots (make-s32vector count -1)))
    (let lp ((i 0))
      (when (##fx< i count)
        (let scan ((s 0))
          (if (##fx>= s +relay-scratch-pool-cap+)
            (##vector-set! slabs i (make-u8vector bpb 0))
            (let ((bf (:- (##vector-ref %relay-scratch-busy s) AtomicFxBox)))
              (if (fx= (atomic-fxbox-compare-and-swap! bf 0 1 (memory-order acquire-release)) 0)
                (let ((cur (##vector-ref %relay-scratch-bufs s)))
                  (if (and (u8vector? cur) (fx= (u8vector-length (:- cur :u8vector)) bpb))
                    (begin
                      (##vector-set! slabs i cur)
                      (s32vector-set! slots i s))
                    (let ((nb (make-u8vector bpb 0)))
                      (##vector-set! %relay-scratch-bufs s nb)
                      (##vector-set! slabs i nb)
                      (s32vector-set! slots i s))))
                (scan (##fx+ s 1))))))
        (lp (##fx+ i 1))))
    (values slabs slots)))

(def (%relay-release-scratch-vec! (slots : :s32vector) (count : :fixnum)) => :void
  (let lp ((i 0))
    (when (##fx< i count)
      (let ((s (s32vector-ref slots i)))
        (when (and (##fx>= s 0) (##fx< s +relay-scratch-pool-cap+))
          (atomic-fxbox-set! (:- (##vector-ref %relay-scratch-busy s) AtomicFxBox)
                             0 (memory-order release))
          (s32vector-set! slots i -1)))
      (lp (##fx+ i 1))))
  (void))

(def (%extract-fast-ring-offsets-and-lens (br : :t) (n : :fixnum))
  (if (not (staging-batch-tx-receipt? br))
    (values #f #f)
    (let ((rcpts (staging-batch-tx-receipt-receipts (:- br staging-batch-tx-receipt))))
      (if (or (not (vector? rcpts)) (fx< (vector-length rcpts) n))
        (values #f #f)
        (let ((offs  (make-s32vector n -1))
              (flens (make-s32vector n 0)))
          (let lp ((i 0))
            (if (##fx>= i n)
              (values offs flens)
              (let ((r (##vector-ref rcpts i)))
                (if (and (staging-tx-receipt? r)
                         (eq? (staging-tx-receipt-route (:- r staging-tx-receipt)) 'fast-ring))
                  (let ((off  (staging-tx-receipt-arena-offset (:- r staging-tx-receipt)))
                        (flen (staging-tx-receipt-frame-bytes (:- r staging-tx-receipt))))
                    (if (and (##fx>= off 0) (##fx> flen 0))
                      (begin
                        (s32vector-set! offs i off)
                        (s32vector-set! flens i flen)
                        (lp (##fx+ i 1)))
                      (values #f #f)))
                  (values #f #f))))))))))

(def (%rx-role-compatible? (cs : cluster-state) (node-id : :string)) => :boolean
  (let ((r (cluster-worker-role cs node-id)))
    (or (eq? r 'decode) (eq? r 'hybrid))))

(def (%rx-worker-eff-did (w : cluster-worker)) => :string
  (let ((d (cluster-worker-did w)))
    (if (and (string? d) (fx> (string-length d) 0))
      d
      (cluster-worker-node-id w))))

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
    (let lp ((i 0))
      (when (##fx< i lim)
        (s32vector-set! sids i -1)
        (lp (##fx+ i 1)))))
  (void))

;; Compact all valid committed slab IDs (`bid >= 0`) from `sids[0..tot-1]` into a dense `s32vector`.
(def (%compact-committed-slab-ids (sids : :s32vector) (tot : :fixnum) (expected : :fixnum))
  (let ((dense (make-s32vector expected -1))
        (lim   (fxmin tot (s32vector-length sids)))
        (out   0))
    (let lp ((i 0))
      (when (##fx< i lim)
        (let ((bid (s32vector-ref sids i)))
          (when (##fx>= bid 0)
            (when (##fx< out expected)
              (s32vector-set! dense out bid))
            (set! out (##fx+ out 1))))
        (lp (##fx+ i 1))))
    (values dense out)))

;; Atomic zero-copy `emmu-seq` assembly from newly committed Plane-A slabs with fail-closed rollback.
;; Returns `(values status seq-or-false)`.
(def (%assemble-rehydrated-seq!
       (fs : staging-federation-session) (wdid : :string) (arena : :t)
       (rx : staging-batch-rx-receipt) (base-st : :symbol)
       (max-seq-blocks : :t) (on-after-assemble : :t))
  (let ((admitted (staging-batch-rx-receipt-blocks-admitted rx))
        (tot      (staging-batch-rx-receipt-blocks-total rx))
        (sids     (staging-batch-rx-receipt-slab-ids rx)))
    (cond
      ((fx<= admitted 0) (values base-st #f))
      ((not (emmu-slab-arena? arena)) (values 'fail-closed-seq-assembly #f))
      (else
       (let-values (((dense dense-n) (%compact-committed-slab-ids sids tot admitted)))
         (let ((eff-max (if (fixnum? max-seq-blocks) max-seq-blocks admitted)))
           (if (or (not (fx= dense-n admitted)) (fx<= eff-max 0) (fx< eff-max admitted))
             (begin
               ;; `emmu-seq-assemble-from-blocks` was NOT called -> release all committed slabs once.
               (emmu-slab-release-batch! arena dense admitted 0)
               (%clear-slab-ids! sids tot)
               (values 'fail-closed-seq-assembly #f))
             (let ((seq (emmu-seq-assemble-from-blocks arena eff-max dense admitted)))
               (cond
                 ((not (emmu-seq? seq))
                  ;; Open-arena `emmu-seq-assemble-from-blocks` releases trailing slabs on `prefix-len == 0`.
                  (%clear-slab-ids! sids tot)
                  (values 'fail-closed-seq-assembly #f))
                 ((not (fx= (emmu-seq-block-count seq) admitted))
                  (emmu-seq-release-all! seq)
                  (%clear-slab-ids! sids tot)
                  (values 'fail-closed-seq-assembly #f))
                 (else
                  (when (procedure? on-after-assemble)
                    (on-after-assemble seq))
                  (if (federation-peer-authenticated? fs wdid)
                    (values base-st seq)
                    (begin
                      (emmu-seq-release-all! seq)
                      (%clear-slab-ids! sids tot)
                      (values 'fail-closed-revoked-midflight #f)))))))))))))

;; Credit-conserved pre-authenticated Decode-side batch RX rehydration & optional zero-copy `emmu-seq` assembly.
(def (cluster-rehydrate-staging-pd-batch!
       (cs : cluster-state)
       (req-id : :string)
       need-decode
       (arena : :t)
       (frames-or-offs : :t)
       (offs-or-lens : :t := #f)
       target-node-id: (target-node-id : :t := #f)
       count: (count-opt : :fixnum := -1)
       dst-slabs: (dst-slabs-opt : :t := #f)
       risk-cap-mnats: (risk-cap-mnats : :integer := +staging-law3-risk-cap-mnats+)
       dedup?: (dedup? : :boolean := #t)
       chunk-cap: (chunk-cap : :fixnum := +staging-rx-batch-max-frames+)
       assemble-seq?: (assemble-seq? : :boolean := #f)
       max-seq-blocks: (max-seq-blocks : :t := #f)
       prompt-hashes: (prompt-hashes : :list := '())
       require-0ulp?: (require-0ulp? : :boolean := #f)
       priority: (priority : :fixnum := 10)
       on-before-fence: (on-before-fence : :t := #f)
       on-after-assemble: (on-after-assemble : :t := #f))
  => cluster-staging-pd-rx-result
  (let ((fsess  (cluster-staging-federation-session cs))
        (ledger (cluster-credit-ledger cs)))
    (cond
      ((not (staging-federation-session? fsess))
       (make-cluster-staging-pd-rx-result
         'fail-closed-no-federation #f #f #f #f #f 0 0 #f #f (credit-ledger-all-conserved? ledger)))
      ((or (< risk-cap-mnats 0) (> risk-cap-mnats +staging-law3-risk-cap-mnats+))
       (make-cluster-staging-pd-rx-result
         'fail-closed-law3 target-node-id #f #f #f #f 0 0 #f #f (credit-ledger-all-conserved? ledger)))
      (else
       (let* ((fs (:- fsess staging-federation-session))
              (w  (%select-rx-worker cs fs target-node-id require-0ulp?)))
         (if (not (cluster-worker? w))
           (make-cluster-staging-pd-rx-result
             'fail-closed-unauthenticated target-node-id #f #f #f #f 0 0 #f #f (credit-ledger-all-conserved? ledger))
           (let* ((wk   (:- w cluster-worker))
                  (nid  (cluster-worker-node-id wk))
                  (wdid (%rx-worker-eff-did wk)))
             (let-values (((lease _hibs)
                           (credit-lease-acquire!
                             ledger nid (string-append req-id ":staging-pd-rx")
                             (alist->stock-4d need-decode) priority: priority auto-hibernate?: #t)))
               (if (not (credit-lease? lease))
                 (make-cluster-staging-pd-rx-result
                   'fail-closed-credit-unavailable nid wdid #f #f #f 0 0 #f #f (credit-ledger-all-conserved? ledger))
                 (let* ((rel-cnt-af (make-atomic-fxbox 0))
                        (release!   (%make-rx-credit-release-once! ledger wk (:- lease credit-lease) rel-cnt-af)))
                   (atomic-fxbox-fetch-add! (cluster-worker-inflight-b wk) 1 (memory-order acquire-release))
                   (with-cleanup-fast
                     (release!)
                     (let* ((fres     (federation-authenticated-pd-batch-rehydrate!
                                        fs wdid arena frames-or-offs offs-or-lens
                                        count: count-opt dst-slabs: dst-slabs-opt
                                        risk-cap-mnats: risk-cap-mnats dedup?: dedup?
                                        chunk-cap: chunk-cap on-before-fence: on-before-fence))
                            (fst      (staging-federation-dispatch-result-status fres))
                            (rx       (staging-federation-dispatch-result-backend-result fres))
                            (has-rx?  (staging-batch-rx-receipt? rx))
                            (ok-rx?   (and has-rx? (or (eq? fst 'ok-rehydrated) (eq? fst 'ok-deduped))))
                            (admitted (if has-rx? (staging-batch-rx-receipt-blocks-admitted (:- rx staging-batch-rx-receipt)) 0))
                            (deduped  (if has-rx? (staging-batch-rx-receipt-blocks-deduped (:- rx staging-batch-rx-receipt)) 0)))
                       (let-values (((final-st seq-opt)
                                     (if (and ok-rx? assemble-seq?)
                                       (%assemble-rehydrated-seq!
                                         fs wdid arena (:- rx staging-batch-rx-receipt) fst max-seq-blocks on-after-assemble)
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

;; End-to-end credit-conserved Arena-to-Arena Prefill `emmu-seq` -> 32:1 Staging TX ->
;; SMP RX -> zero-copy Decode `emmu-seq` relay (0 pinned carriers, 0 leaked slabs/credits).
(def (cluster-relay-staging-pd-seq!
       (cs : cluster-state)
       (req-id : :string)
       need-decode
       (prefill-seq : :t)
       (decode-arena : :t)
       (block-idx-base : :fixnum)
       (raw-floor-q16 : :fixnum)
       (fresh? : :boolean)
       (live-h-mbits : :fixnum)
       (margin-milli : :fixnum)
       (risk-mnats : :integer)
       start-idx: (start-idx : :fixnum := 0)
       block-count: (block-count-opt : :fixnum := -1)
       target-node-id: (target-node-id : :t := #f)
       max-seq-blocks: (max-seq-blocks : :t := #f)
       dedup?: (dedup? : :boolean := #t)
       prompt-hashes: (prompt-hashes : :list := '())
       require-0ulp?: (require-0ulp? : :boolean := #f)
       priority: (priority : :fixnum := 10)
       flops: (flops : :integer := 1000)
       latency-us: (latency-us : :flonum := 10.0)
       achieved-gb-s: (achieved-gb-s : :flonum := 135.0)
       max-batch-wrs: (max-batch-wrs : :fixnum := +staging-batch-max-wrs+)
       on-before-fence: (on-before-fence : :t := #f)
       on-after-assemble: (on-after-assemble : :t := #f))
  => cluster-staging-pd-relay-result
  (let ((fsess  (cluster-staging-federation-session cs))
        (ledger (cluster-credit-ledger cs)))
    (cond
      ((not (staging-federation-session? fsess))
       (make-cluster-staging-pd-relay-result
         'fail-closed-no-federation #f #f #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger)))
      ((or (< risk-mnats 0) (> risk-mnats +staging-law3-risk-cap-mnats+))
       (make-cluster-staging-pd-relay-result
         'fail-closed-law3 target-node-id #f #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger)))
      ((or (not (emmu-seq? prefill-seq)) (emmu-seq-released? prefill-seq)
           (not (emmu-slab-arena? decode-arena)) (fx< start-idx 0))
       (make-cluster-staging-pd-relay-result
         'fail-closed-invalid-seq target-node-id #f #f #f #f 0 0 0 0 (credit-ledger-all-conserved? ledger)))
      (else
       (let* ((pseq   (:- prefill-seq emmu-seq))
              (parena (emmu-seq-arena pseq))
              (darena (:- decode-arena emmu-slab-arena))
              (pbpb   (emmu-slab-arena-bytes-per-block parena))
              (dbpb   (emmu-slab-arena-bytes-per-block darena))
              (pblks  (emmu-seq-block-count pseq))
              (cnt    (if (fx>= block-count-opt 0) block-count-opt (fx- pblks start-idx))))
         (cond
           ((not (fx= pbpb dbpb))
            (make-cluster-staging-pd-relay-result
              'fail-closed-block-size-mismatch target-node-id #f #f #f #f 0 0 0 0
              (credit-ledger-all-conserved? ledger)))
           ((or (fx<= cnt 0) (fx> (fx+ start-idx cnt) pblks))
            (make-cluster-staging-pd-relay-result
              'fail-closed-invalid-seq target-node-id #f #f #f #f 0 0 0 0
              (credit-ledger-all-conserved? ledger)))
           (else
            (let* ((fs (:- fsess staging-federation-session))
                   (w  (%select-rx-worker cs fs target-node-id require-0ulp?)))
              (if (not (cluster-worker? w))
                (make-cluster-staging-pd-relay-result
                  'fail-closed-unauthenticated target-node-id #f #f #f #f 0 0 0 0
                  (credit-ledger-all-conserved? ledger))
                (let* ((wk   (:- w cluster-worker))
                       (nid  (cluster-worker-node-id wk))
                       (wdid (%rx-worker-eff-did wk))
                       (lens (make-s32vector cnt pbpb)))
                  (let-values (((slabs slots) (%relay-acquire-scratch-vec! cnt pbpb)))
                    (with-cleanup-fast
                      (%relay-release-scratch-vec! slots cnt)
                      (let ((rrc (emmu-seq-read-blocks-batch! pseq start-idx cnt slabs lens)))
                        (if (not (fx= rrc cnt))
                          (make-cluster-staging-pd-relay-result
                            'fail-closed-prefill-read nid wdid #f #f #f 0 0 0 0
                            (credit-ledger-all-conserved? ledger))
                          (let* ((txr   (cluster-dispatch-staging-pd-batch!
                                          cs req-id need-decode block-idx-base slabs
                                          raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                                          target-node-id: nid
                                          require-0ulp?: require-0ulp? priority: priority
                                          flops: flops latency-us: latency-us
                                          achieved-gb-s: achieved-gb-s max-batch-wrs: max-batch-wrs
                                          collect-receipts?: #t))
                                 (tx-st (cluster-staging-pd-batch-result-status txr))
                                 (tx-br (cluster-staging-pd-batch-result-batch-receipt txr))
                                 (dbell (cluster-staging-pd-batch-result-doorbells-rung txr))
                                 (saved (cluster-staging-pd-batch-result-shannon-bytes-saved txr)))
                            (let-values (((offs flens)
                                          (if (eq? tx-st 'ok-chained-fast)
                                            (%extract-fast-ring-offsets-and-lens tx-br cnt)
                                            (values #f #f))))
                              (if (not (and (s32vector? offs) (s32vector? flens)))
                                (make-cluster-staging-pd-relay-result
                                  (if (eq? tx-st 'ok-chained-fast) 'fail-closed-tx-offset-unavailable tx-st)
                                  nid wdid txr #f #f 0 0 dbell saved
                                  (credit-ledger-all-conserved? ledger))
                                (let* ((rxr   (cluster-rehydrate-staging-pd-batch!
                                                cs req-id need-decode darena
                                                (:- offs :s32vector) (:- flens :s32vector)
                                                target-node-id: nid count: cnt
                                                risk-cap-mnats: +staging-law3-risk-cap-mnats+
                                                dedup?: dedup? assemble-seq?: #t
                                                max-seq-blocks: max-seq-blocks
                                                prompt-hashes: prompt-hashes
                                                require-0ulp?: require-0ulp? priority: priority
                                                on-before-fence: on-before-fence
                                                on-after-assemble: on-after-assemble))
                                       (rx-st (cluster-staging-pd-rx-result-status rxr))
                                       (dseq  (cluster-staging-pd-rx-result-assembled-seq rxr))
                                       (adm   (cluster-staging-pd-rx-result-blocks-admitted rxr))
                                       (ded   (cluster-staging-pd-rx-result-blocks-deduped rxr))
                                       (fst   (cond
                                                ((eq? rx-st 'ok-rehydrated) 'ok-relayed)
                                                ((eq? rx-st 'ok-deduped) 'ok-deduped)
                                                (else rx-st))))
                                  (make-cluster-staging-pd-relay-result
                                    fst nid wdid txr rxr dseq adm ded dbell saved
                                    (credit-ledger-all-conserved? ledger))))))))))))))))))))
