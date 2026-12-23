;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Authenticated Federation Session & Failover Cascade Orchestrator
;;; (`server/actor-protocol/features/staging-transport/federation-session.ss`, `48.02`..`48.07`).
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, `final: #t` structs, `< 500` LOC:
;;;   - Pre-ring fail-closed UCAN admission + tri-backend hardware route enforcement.
;;;   - Single-block, 32:1 chained-WR batch, and SRFI-226 async/Tree-Race P/D dispatch.
;;;   - Atomic `SIGKILL` / `ACL 507015` / UCAN revocation cascade + Bucket-3 `Sigma_c` takeover.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-status-ok+ +interconnect-qp-state-reset+
                 interconnect-ep-program-qp-transition! interconnect-ep-bringup-uc-qp!)
        (only-in :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
                 byzantine-epistemic-mesh byzantine-epistemic-mesh?
                 byzantine-mesh-revocation-epoch byzantine-mesh-revoke-epoch!)
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
                 bucket-zero-gossip-state bucket-zero-gossip-state?
                 bucket-zero-advance-revocation-epoch!)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-law3-risk-cap-mnats+)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
                 emmu-slab-arena? emmu-slab-release-batch!)
        "./objects.ss" "./ensemble-wire-adapter.ss" "./pd-staging-handoff.ss"
        "./batch-stream.ss" "./batch-rx-stream.ss" "./pd-tree-race.ss"
        "./tri-backend-controller.ss" "./control-plane-handshake.ss")

(export (struct-out staging-federation-session) (struct-out staging-federation-dispatch-result)
        (struct-out staging-failover-cascade-report) create-staging-federation-session
        federation-admit-peer-offer! federation-bringup-peer-qp! federation-peer-authenticated?
        federation-authenticated-pd-dispatch! federation-authenticated-pd-dispatch-async!
        federation-authenticated-pd-batch-dispatch! federation-authenticated-pd-batch-rehydrate!
        federation-authenticated-tree-race!
        federation-checkpoint-peer-sigma! federation-failover-and-revoke-cascade!
        federation-session-snapshot)

(def (%fs-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt)))) (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))
(def (%fs-make-sharded-counter) => :vector
  (let* ((n (%fs-pow2-cap (##current-vm-processor-count) 2 64)) (clw (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8))) (v (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((cell (##still-copy (make-vector clw 0))) (b (##still-copy (make-atomic-fxbox 0))))
          (##unchecked-structure-set! b cell 1 #f #f) (vector-set! v i (:- b AtomicFxBox))) (lp (fx+ i 1)))) v))
(def (%fs-inc! (v : :vector)) => :void
  (atomic-fxbox-fetch-add! (:- (##vector-ref v (##fxand (:- (eq?-hash (current-thread)) :fixnum) (##fx- (##vector-length v) 1))) AtomicFxBox) 1 (memory-order relaxed)) (void))
(def (%fs-sum (v : :vector)) => :fixnum
  (let ((n (##vector-length v))) (let lp ((i 0) (acc 0)) (if (##fx>= i n) acc (lp (##fx+ i 1) (##fx+ acc (atomic-fxbox-ref (:- (##vector-ref v i) AtomicFxBox) (memory-order acquire))))))))

(defstruct staging-federation-session
  ((local-did : :string) (control-plane : staging-control-plane-registry)
   (coordinator : pd-staging-handoff-coordinator) (auth-dispatch-ok-af : :vector)
   (auth-reject-unauth-af : AtomicFxBox) (auth-reject-revoked-af : AtomicFxBox)
   (auth-reject-hardware-af : AtomicFxBox) (sigma-reject-auth-af : AtomicFxBox)
   (failover-cascades-af : AtomicFxBox) (revocation-waves-af : AtomicFxBox))
  id: tao3k/kontinuum#staging-federation-session final: #t)

(defstruct staging-federation-dispatch-result
  ((status : :symbol) (peer-did : :string) (hardware-route : :symbol)
   (session-epoch : :fixnum) (backend-result : :t))
  id: tao3k/kontinuum#staging-federation-dispatch-result final: #t)

(defstruct staging-failover-cascade-report
  ((failed-peer-did : :string) (die-quarantined? : :boolean) (revoked-sessions : :fixnum)
   (effective-epoch : :fixnum) (sigma-recovery : staging-sigma-recovery) (gossip-wave-report : :t))
  id: tao3k/kontinuum#staging-failover-cascade-report final: #t)

(def (%advance-control-plane-epoch!
       (reg : staging-control-plane-registry)
       (target-epoch : :fixnum)) => :fixnum
  (let ((box (staging-control-plane-registry-min-rev-epoch-af reg)))
    (let lp ()
      (let ((cur (atomic-fxbox-ref box (memory-order acquire))))
        (if (fx>= cur target-epoch)
          cur
          (let ((prev (atomic-fxbox-compare-and-swap!
                        box cur target-epoch (memory-order acquire-release))))
            (if (fx= prev cur) target-epoch (lp))))))))

(def (%advance-coordinator-epoch!
       (coord : pd-staging-handoff-coordinator)
       (target-epoch : :fixnum)) => :fixnum
  (using (c coord :- pd-staging-handoff-coordinator)
    (let ((eff target-epoch))
      (when (byzantine-epistemic-mesh? c.epistemic-mesh)
        (let ((m (:- c.epistemic-mesh byzantine-epistemic-mesh)))
          (let lp ()
            (let ((mep (byzantine-mesh-revocation-epoch m)))
              (if (fx< mep eff)
                (begin
                  (byzantine-mesh-revoke-epoch! m #f)
                  (lp))
                (set! eff mep))))))
      (when (bucket-zero-gossip-state? c.gossip-state)
        (set! eff (bucket-zero-advance-revocation-epoch!
                    (:- c.gossip-state bucket-zero-gossip-state) eff)))
      eff)))

(def (create-staging-federation-session
       (local-did : :string)
       (coordinator : pd-staging-handoff-coordinator)
       (control-plane-opt : :t := #f)
       (initial-epoch : :fixnum := 1)) => staging-federation-session
  (let ((cp (if (staging-control-plane-registry? control-plane-opt)
              (:- control-plane-opt staging-control-plane-registry)
              (create-staging-control-plane-for-transport
                (pd-staging-handoff-coordinator-transport coordinator)))))
    (%advance-control-plane-epoch! cp initial-epoch)
    (make-staging-federation-session
      local-did cp coordinator
      (%fs-make-sharded-counter) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (federation-admit-peer-offer! (fsess : staging-federation-session) (offer : staging-handshake-offer))
  (staging-handshake-admit-offer! (staging-federation-session-control-plane fsess) offer))

(def (federation-peer-authenticated? (fsess : staging-federation-session) (peer-did : :string)) => :boolean
  (let ((sess (staging-handshake-peer-session (staging-federation-session-control-plane fsess) peer-did)))
    (and (staging-peer-session? sess) (staging-peer-session-active? (:- sess staging-peer-session)))))

;; Shared fail-closed UCAN/session admission guard (0 bytes touch the staging ring on reject).
(def (%federation-admit-peer-session!
       (fs : staging-federation-session)
       (peer-did : :string))
  (let ((sess (staging-handshake-peer-session
                (staging-federation-session-control-plane fs) peer-did)))
    (cond
      ((not (staging-peer-session? sess))
       (atomic-fxbox-fetch-add!
         (staging-federation-session-auth-reject-unauth-af fs) 1 (memory-order acquire-release))
       (values #f (make-staging-federation-dispatch-result
                    'fail-closed-unauthenticated-peer peer-did 'unauthenticated 0 #f)))
      ((not (staging-peer-session-active? (:- sess staging-peer-session)))
       (atomic-fxbox-fetch-add!
         (staging-federation-session-auth-reject-revoked-af fs) 1 (memory-order acquire-release))
       (values #f (make-staging-federation-dispatch-result
                    'fail-closed-revoked-peer peer-did 'revoked
                    (staging-peer-session-session-epoch (:- sess staging-peer-session)) #f)))
      (else
       (values (:- sess staging-peer-session) #f)))))

(def (%federation-record-dispatch-outcome!
       (fs : staging-federation-session)
       (peer-did : :string)
       (ps : staging-peer-session)
       (bres : tri-backend-dispatch-result)) => staging-federation-dispatch-result
  (let ((bst    (tri-backend-dispatch-result-status bres))
        (broute (tri-backend-dispatch-result-hardware-route bres)))
    (cond
      ((or (eq? bst 'ok) (eq? bst 'ok-ip-escape))
       (%fs-inc! (staging-federation-session-auth-dispatch-ok-af fs)))
      ((eq? bst 'fail-closed-hardware)
       (atomic-fxbox-fetch-add!
         (staging-federation-session-auth-reject-hardware-af fs) 1 (memory-order acquire-release))))
    (make-staging-federation-dispatch-result
      bst peer-did broute (staging-peer-session-session-epoch ps) bres)))

;; Fail-closed authenticated P/D KV dispatch:
;; Rejects unknown or revoked peers BEFORE touching `tri-backend-dispatch-pd-kv!`
;; or the 32 MiB Universal Staging Ring.
(def (federation-authenticated-pd-dispatch!
       (fsess : staging-federation-session) (peer-did : :string) (actor-name : :string)
       (block-idx : :fixnum) (slab-u8 : :u8vector) (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       batch-wrs: (batch-wrs : :fixnum := 1) aligned-offset: (aligned-offset : :fixnum := 0)
       strided-2d?: (strided-2d? : :boolean := #f) piggyback-gossip?: (piggyback-gossip? : :boolean := #f)
       flops: (flops : :integer := 1000000) latency-us: (latency-us : :t := #f)
       achieved-gb-s: (achieved-gb-s : :t := #f)) => staging-federation-dispatch-result
  (using (fs fsess :- staging-federation-session)
    (let-values (((ps-opt rej) (%federation-admit-peer-session! fs peer-did)))
      (if (not ps-opt)
        (:- rej staging-federation-dispatch-result)
        (using (ps (:- ps-opt staging-peer-session) :- staging-peer-session)
          (let* ((ctrl      (staging-control-plane-registry-controller fs.control-plane))
                 (eff-iface (if (eq? ps.hardware-route 'downgrade-ip-bypass) "bridge0" "rdma_en0"))
                 (eff-plane (if (eq? ps.backend-kind 'ascend-hixl) 'hixl-plane-f 'none))
                 (bres      (tri-backend-dispatch-pd-kv!
                              ctrl fs.coordinator peer-did actor-name block-idx slab-u8 raw-floor-q16 fresh?
                              live-h-mbits margin-milli risk-mnats iface-name: eff-iface batch-wrs: batch-wrs
                              die-id: ps.die-id plane-sym: eff-plane aligned-offset: aligned-offset
                              strided-2d?: strided-2d? piggyback-gossip?: piggyback-gossip?
                              flops: flops latency-us: latency-us achieved-gb-s: achieved-gb-s)))
            (%federation-record-dispatch-outcome! fs peer-did ps bres)))))))

;; Fail-closed zero-pinned-carrier SRFI-226 async authenticated P/D KV dispatch.
(def (federation-authenticated-pd-dispatch-async!
       (fsess : staging-federation-session) (peer-did : :string) (actor-name : :string)
       (block-idx : :fixnum) (slab-u8 : :u8vector) (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       batch-wrs: (batch-wrs : :fixnum := 1) aligned-offset: (aligned-offset : :fixnum := 0)
       strided-2d?: (strided-2d? : :boolean := #f) piggyback-gossip?: (piggyback-gossip? : :boolean := #f)
       on-ticket-armed: (on-ticket-armed : :t := #f) flops: (flops : :integer := 1000000)
       latency-us: (latency-us : :t := #f) achieved-gb-s: (achieved-gb-s : :t := #f)) => staging-federation-dispatch-result
  (using (fs fsess :- staging-federation-session)
    (let-values (((ps-opt rej) (%federation-admit-peer-session! fs peer-did)))
      (if (not ps-opt)
        (:- rej staging-federation-dispatch-result)
        (using (ps (:- ps-opt staging-peer-session) :- staging-peer-session)
          (let* ((ctrl      (staging-control-plane-registry-controller fs.control-plane))
                 (eff-iface (if (eq? ps.hardware-route 'downgrade-ip-bypass) "bridge0" "rdma_en0"))
                 (eff-plane (if (eq? ps.backend-kind 'ascend-hixl) 'hixl-plane-f 'none))
                 (bres      (tri-backend-dispatch-pd-kv-async!
                              ctrl fs.coordinator peer-did actor-name block-idx slab-u8 raw-floor-q16 fresh?
                              live-h-mbits margin-milli risk-mnats iface-name: eff-iface batch-wrs: batch-wrs
                              die-id: ps.die-id plane-sym: eff-plane aligned-offset: aligned-offset
                              strided-2d?: strided-2d? piggyback-gossip?: piggyback-gossip?
                              on-ticket-armed: on-ticket-armed flops: flops latency-us: latency-us achieved-gb-s: achieved-gb-s)))
            (%federation-record-dispatch-outcome! fs peer-did ps bres)))))))

;; Fail-closed authenticated 32:1 chained-WR multi-block P/D KV batch dispatch:
;; Enforces pre-ring UCAN admission, tri-backend hardware admission (`TB5`/`RoCEv2`/`Ascend ACL 507015`),
;; Law-3 pre-gate (`0` doorbells on reject), and post-batch mid-flight revocation fencing.
(def (federation-authenticated-pd-batch-dispatch!
       (fsess : staging-federation-session) (peer-did : :string) (actor-name : :string)
       (block-idx-base : :fixnum) (slabs-vec : :vector)
       (raw-floor-q16 : :fixnum) (fresh? : :boolean) (live-h-mbits : :fixnum)
       (margin-milli : :fixnum) (risk-mnats : :integer)
       aligned-offset: (aligned-offset : :fixnum := 0) strided-2d?: (strided-2d? : :boolean := #f)
       flops: (flops : :integer := 1000) latency-us: (latency-us : :flonum := 10.0)
       achieved-gb-s: (achieved-gb-s : :flonum := 135.0)
       max-batch-wrs: (max-batch-wrs : :fixnum := +staging-batch-max-wrs+)
       count: (count-opt : :fixnum := -1) collect-receipts?: (collect-receipts? : :boolean := #f)
       out-offs: (out-offs : :t := #f) out-flens: (out-flens : :t := #f)
       src-offs: (src-offs : :t := #f) src-len: (src-len : :fixnum := -1)
       post-encode-verify-fn: (post-encode-verify-fn : :t := #f)) => staging-federation-dispatch-result
  (using (fs fsess :- staging-federation-session)
    (let-values (((ps-opt rej) (%federation-admit-peer-session! fs peer-did)))
      (let ((n (if (fx>= count-opt 0) (fxmin count-opt (vector-length slabs-vec)) (vector-length slabs-vec))))
        (cond
          ((not ps-opt) (:- rej staging-federation-dispatch-result))
          ((fx<= n 0)
           (make-staging-federation-dispatch-result 'fail-closed-empty peer-did 'empty (staging-peer-session-session-epoch (:- ps-opt staging-peer-session)) #f))
          (else
           (using (ps (:- ps-opt staging-peer-session) :- staging-peer-session)
             (let* ((ctrl      (staging-control-plane-registry-controller fs.control-plane))
                    (eff-iface (if (eq? ps.hardware-route 'downgrade-ip-bypass) "bridge0" "rdma_en0"))
                    (eff-plane (if (eq? ps.backend-kind 'ascend-hixl) 'hixl-plane-f 'none))
                    (sample    (if (fx>= src-len 0) src-len (u8vector-length (:- (vector-ref slabs-vec 0) :u8vector)))))
               (let-values (((ok? hw-route _pslot bcap slot-ov cong-lvl)
                             (tri-backend-resolve-batch-route! ctrl peer-did sample eff-iface n ps.die-id eff-plane aligned-offset strided-2d?)))
                 (if (not ok?)
                   (begin
                     (atomic-fxbox-fetch-add! fs.auth-reject-hardware-af 1 (memory-order acquire-release))
                     (make-staging-federation-dispatch-result 'fail-closed-hardware peer-did hw-route ps.session-epoch #f))
                   (let* ((eff-cap (if (eq? (tri-backend-controller-backend-kind ctrl) 'linux-rocev2)
                                     (fxmax 1 (fxmin max-batch-wrs bcap)) (fxmax 1 (fxmin max-batch-wrs +staging-batch-max-wrs+))))
                          (br      (pd-staging-dispatch-kv-batch-handoff!
                                     fs.coordinator peer-did actor-name block-idx-base slabs-vec
                                     raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                                     flops latency-us achieved-gb-s slot-ov cong-lvl eff-cap
                                     collect-receipts? out-offs out-flens n src-offs src-len post-encode-verify-fn))
                          (bst     (staging-batch-tx-receipt-status br))
                          (sent?   (and (memq bst '(ok-chained-fast ok-mixed-escape ok-ip-escape)) #t))
                          (still?  (and sent? (federation-peer-authenticated? fsess peer-did)))
                          (out-st  (cond
                                     ((and sent? (not still?))
                                      (atomic-fxbox-fetch-add! fs.auth-reject-revoked-af 1 (memory-order acquire-release))
                                      'fail-closed-revoked-midflight)
                                     ((not sent?) bst)
                                     ((or (eq? bst 'ok-ip-escape) (memq hw-route '(ip-deflect downgrade-ip-bypass ip-escape-deflect)))
                                      'ok-ip-escape)
                                     (else 'ok))))
                     (when still?
                       (when (and (eq? (tri-backend-controller-backend-kind ctrl) 'linux-rocev2)
                                  (eq? hw-route 'roce-batched))
                         (roce-enqueue-wr-coalesced!
                           ctrl (fxmax 1 (fxmin eff-cap (staging-batch-tx-receipt-wrs-posted br))) force-flush?: #t))
                       (%fs-inc! fs.auth-dispatch-ok-af))
                     (make-staging-federation-dispatch-result out-st peer-did hw-route ps.session-epoch br))))))))))))

;; Fail-closed authenticated receive-side batch rehydration into Plane-A `emmu-arena-runtime`:
;; pre-ring UCAN admission (`0` reads/Plane-A touch on reject), two-stage SMP batch verify+decode+commit,
;; and post-batch mid-flight UCAN revocation fence with single-lock atomic Plane-A slab rollback.
(def (federation-authenticated-pd-batch-rehydrate!
       (fsess : staging-federation-session) (peer-did : :string) (arena : :t)
       (frames-or-offs : :t) (offs-or-lens : :t := #f)
       count: (count-opt : :fixnum := -1) dst-slabs: (dst-slabs-opt : :t := #f)
       risk-cap-mnats: (risk-cap-mnats : :integer := +staging-law3-risk-cap-mnats+)
       dedup?: (dedup? : :boolean := #t)
       chunk-cap: (chunk-cap : :fixnum := +staging-rx-batch-max-frames+)
       on-before-fence: (on-before-fence : :t := #f)) => staging-federation-dispatch-result
  (using (fs fsess :- staging-federation-session)
    (let-values (((ps-opt rej) (%federation-admit-peer-session! fs peer-did)))
      (if (not ps-opt)
        (:- rej staging-federation-dispatch-result)
        (using (ps (:- ps-opt staging-peer-session) :- staging-peer-session)
          (let* ((ep (staging-ensemble-wire-transport-staging-ep
                       (pd-staging-handoff-coordinator-transport fs.coordinator)))
                 (frames? (and (vector? frames-or-offs)
                               (fx> (vector-length (:- frames-or-offs :vector)) 0)
                               (u8vector? (vector-ref (:- frames-or-offs :vector) 0))))
                 (rx (if frames?
                       (staging-rx-verify-and-decode-frames-batch!
                         ep arena (:- frames-or-offs :vector) offs-or-lens
                         dst-slabs-opt risk-cap-mnats dedup? chunk-cap)
                       (staging-rx-rehydrate-from-endpoint-batch!
                         ep arena frames-or-offs offs-or-lens count-opt
                         dst-slabs-opt risk-cap-mnats dedup? chunk-cap)))
                 (rst (staging-batch-rx-receipt-status rx))
                 (ok-rx? (and (memq rst '(ok-rehydrated ok-deduped)) #t)))
            (when (procedure? on-before-fence) (on-before-fence rx))
            (if (and ok-rx? (not (federation-peer-authenticated? fsess peer-did)))
              (begin
                (when (emmu-slab-arena? arena)
                  (let ((sids (staging-batch-rx-receipt-slab-ids rx))
                        (tot  (staging-batch-rx-receipt-blocks-total rx)))
                    (emmu-slab-release-batch! arena sids tot 0)
                    (let clr ((i 0))
                      (when (##fx< i tot) (s32vector-set! sids i -1) (clr (##fx+ i 1))))))
                (atomic-fxbox-fetch-add! fs.auth-reject-revoked-af 1 (memory-order acquire-release))
                (make-staging-federation-dispatch-result 'fail-closed-revoked-midflight peer-did 'revoked ps.session-epoch rx))
              (begin
                (when ok-rx? (%fs-inc! fs.auth-dispatch-ok-af))
                (make-staging-federation-dispatch-result rst peer-did ps.hardware-route ps.session-epoch rx)))))))))

;; Fail-closed authenticated Federated Tree-Race speculative quorum (pre-ring auth + per-branch hw + post-resume fence).
(def (federation-authenticated-tree-race!
       (fsess : staging-federation-session) (peer-dids : :list) (actor-name : :string)
       (block-idx : :fixnum) (slab-u8 : :u8vector) (raw-floor-q16 : :fixnum) (fresh? : :boolean)
       (live-h-mbits : :fixnum) (margin-milli : :fixnum) (risk-mnats : :integer)
       (max-quanta : :fixnum := 64) aligned-offset: (aligned-offset : :fixnum := 0)
       on-branch-armed: (on-branch-armed : :t := #f)) => pd-tree-race-result
  (using (fs fsess :- staging-federation-session)
    (let-values (((admitted-dids admitted-sessions)
                  (let lp ((xs peer-dids) (dacc '()) (sacc '()))
                    (if (null? xs)
                      (values (reverse dacc) (list->vector (reverse sacc)))
                      (let ((pdid (:- (car xs) :string)))
                        (let-values (((ps-opt _rej) (%federation-admit-peer-session! fs pdid)))
                          (if ps-opt
                            (lp (cdr xs) (cons pdid dacc) (cons ps-opt sacc))
                            (lp (cdr xs) dacc sacc))))))))
      (if (null? admitted-dids)
        (make-pd-tree-race-result 'fail-closed-unauthenticated #f -1 #f 0 0 0)
        (let* ((ctrl (staging-control-plane-registry-controller fs.control-plane))
               (res  (pd-staging-dispatch-tree-race!
                       fs.coordinator admitted-dids actor-name block-idx slab-u8
                       raw-floor-q16 fresh? live-h-mbits margin-milli risk-mnats
                       1000000 10.0 4.0 max-quanta
                       dispatch-branch:
                       (lambda (idx pdid on-armed)
                         (using (ps (:- (vector-ref admitted-sessions idx) staging-peer-session)
                                 :- staging-peer-session)
                           (let* ((eff-iface (if (eq? ps.hardware-route 'downgrade-ip-bypass) "bridge0" "rdma_en0"))
                                  (eff-plane (if (eq? ps.backend-kind 'ascend-hixl) 'hixl-plane-f 'none))
                                  (bres      (tri-backend-dispatch-pd-kv-async!
                                               ctrl fs.coordinator pdid actor-name block-idx
                                               slab-u8 raw-floor-q16 fresh? live-h-mbits margin-milli
                                               risk-mnats
                                               iface-name: eff-iface
                                               die-id: ps.die-id
                                               plane-sym: eff-plane
                                               aligned-offset: aligned-offset
                                               on-ticket-armed: on-armed))
                                  (bst       (tri-backend-dispatch-result-status bres)))
                             (when (eq? bst 'fail-closed-hardware)
                               (atomic-fxbox-fetch-add! fs.auth-reject-hardware-af 1 (memory-order acquire-release)))
                             (cons (or (eq? bst 'ok) (eq? bst 'ok-ip-escape))
                                   (tri-backend-dispatch-result-handoff-result bres)))))
                       admit-winner?:
                       (lambda (pdid _hres)
                         (federation-peer-authenticated? fsess pdid))
                       on-branch-armed: on-branch-armed
                       on-branch-rejected:
                       (lambda (_pdid _reason)
                         (atomic-fxbox-fetch-add! fs.auth-reject-revoked-af 1 (memory-order acquire-release))))))
          (when (eq? (pd-tree-race-result-status res) 'ok) (%fs-inc! fs.auth-dispatch-ok-af))
          res)))))

;; Fail-closed authenticated Bucket-3 `Sigma_c` checkpoint (self or admitted active peer only).
(def (federation-checkpoint-peer-sigma!
       (fsess : staging-federation-session) (peer-did : :string) (epoch-seq : :integer)
       (risk-mnats : :integer) (sigma-u8 : :u8vector) (sigma-len : :fixnum := -1)) => :integer
  (using (fs fsess :- staging-federation-session)
    (let ((self? (string=? peer-did fs.local-did)))
      (if self?
        (pd-staging-checkpoint-sigma!
          fs.coordinator 0 1 epoch-seq risk-mnats sigma-u8 sigma-len)
        (let ((sess (staging-handshake-peer-session fs.control-plane peer-did)))
          (if (and (staging-peer-session? sess)
                   (staging-peer-session-active? (:- sess staging-peer-session)))
            (using (ps (:- sess staging-peer-session) :- staging-peer-session)
              (pd-staging-checkpoint-sigma!
                fs.coordinator ps.peer-slot ps.ucan-cap-slot
                epoch-seq risk-mnats sigma-u8 sigma-len))
            (begin
              (atomic-fxbox-fetch-add! fs.sigma-reject-auth-af 1 (memory-order acquire-release))
              -1)))))))

;; Atomic failover & revocation cascade: die quarantine -> UCAN revoke -> Bucket-3 `Sigma_c` recovery -> unified epoch & Bucket-0 wave.
(def (federation-failover-and-revoke-cascade!
       (fsess : staging-federation-session) (failed-peer-did : :string) (new-epoch : :fixnum)
       (surviving-peer-coords : :list := '()) acl-code: (acl-code-opt : :t := #f)
       die-id-override: (die-id-override : :t := #f) epoch-seq: (epoch-seq : :integer := 9001)
       risk-mnats: (risk-mnats : :integer := 20) adversary-frames: (adversary-frames : :list := '())) => staging-failover-cascade-report
  (using (fs fsess :- staging-federation-session)
    (let* ((cp       fs.control-plane)
           (ctrl     (staging-control-plane-registry-controller cp))
           (coord    fs.coordinator)
           (sess     (staging-handshake-peer-session cp failed-peer-did))
           (has-s?   (staging-peer-session? sess))
           (gs       (pd-staging-handoff-coordinator-gossip-state coord))
           (mesh     (pd-staging-handoff-coordinator-epistemic-mesh coord))
           (die-id   (cond
                       ((fixnum? die-id-override) die-id-override)
                       (has-s? (staging-peer-session-die-id (:- sess staging-peer-session)))
                       (else -1)))
           (do-quar? (and (fx>= die-id 0)
                          (or (and (fixnum? acl-code-opt) (fx> acl-code-opt 0))
                              (and has-s?
                                   (eq? (staging-peer-session-backend-kind
                                          (:- sess staging-peer-session))
                                        'ascend-hixl)))))
           (quar?    (if do-quar?
                       (begin
                         (ascend-report-die-fault!
                           ctrl die-id
                           (if (fixnum? acl-code-opt) acl-code-opt +ascend-acl-die-poison-code+)
                           #f new-epoch)
                         #t)
                       #f))
           (killed   (if has-s?
                       (let* ((ps    (:- sess staging-peer-session))
                              (uslot (staging-peer-session-ucan-cap-slot ps))
                              (pslot (staging-peer-session-peer-slot ps))
                              (fep   (staging-transport-endpoint-fast-ep
                                       (staging-ensemble-wire-transport-staging-ep
                                         (pd-staging-handoff-coordinator-transport coord)))))
                         (when (and (fx>= pslot 0) (fx< pslot 10))
                           (interconnect-ep-program-qp-transition!
                             fep pslot +interconnect-qp-state-reset+ 0 0 0 0 5 new-epoch #f))
                         (if (fx> uslot 0)
                           (staging-handshake-revoke-ucan! cp uslot new-epoch gs mesh)
                           0))
                       0))
           (base-ep  (%advance-control-plane-epoch! cp new-epoch))
           (rec      (pd-staging-takeover-peer-sigma! coord base-ep))
           (post-ep  (%advance-coordinator-epoch! coord base-ep))
           (eff-ep   (%advance-control-plane-epoch! cp post-ep)))
      (atomic-fxbox-fetch-add! fs.failover-cascades-af 1 (memory-order acquire-release))
      ;; Advance every surviving peer coordinator to the unified `eff-ep` fence before
      ;; delivering the authenticated Bucket-0 CRDT sync wave + optional adversary probes.
      (for-each
        (lambda (rcoord)
          (%advance-coordinator-epoch! rcoord eff-ep))
        surviving-peer-coords)
      (let ((wave (if (and (pair? surviving-peer-coords)
                           (byzantine-epistemic-mesh? mesh))
                    (let ((w (staging-federation-gossip-sync-round!
                               cp coord #f surviving-peer-coords
                               epoch-seq risk-mnats adversary-frames)))
                      (atomic-fxbox-fetch-add! fs.revocation-waves-af 1 (memory-order acquire-release))
                      w)
                    #f)))
        (make-staging-failover-cascade-report
          failed-peer-did quar? killed eff-ep rec wave)))))

;; Program the C11 control-partition QP mailbox (`RESET -> INIT -> RTR -> RTS`) for an
;; already-admitted direct-UC peer session (`0` new FFI exports; fail-closed on IP-downgraded,
;; unauthenticated, or revoked peers).
(def (federation-bringup-peer-qp!
       (fsess : staging-federation-session) (peer-did : :string)
       (remote-psn : :fixnum := 1) (remote-lid : :fixnum := 0) (path-mtu : :fixnum := 5)
       (remote-gid-opt : :t := #f)) => :symbol
  (using (fs fsess :- staging-federation-session)
    (let ((sess (staging-handshake-peer-session fs.control-plane peer-did)))
      (cond
        ((not (staging-peer-session? sess)) 'reject-unauthenticated)
        ((not (staging-peer-session-active? (:- sess staging-peer-session))) 'reject-revoked)
        (else
         (using (ps (:- sess staging-peer-session) :- staging-peer-session)
           (if (memq ps.hardware-route '(downgrade-ip-bypass ip-deflect revoked))
             'skip-ip-bypass
             (let* ((fep (staging-transport-endpoint-fast-ep
                           (staging-ensemble-wire-transport-staging-ep
                             (pd-staging-handoff-coordinator-transport fs.coordinator))))
                    (rc  (interconnect-ep-bringup-uc-qp!
                           fep ps.peer-slot ps.qpn remote-psn remote-lid
                           ps.gid-index path-mtu ps.session-epoch remote-gid-opt)))
               (if (fx= rc +interconnect-status-ok+) 'rts-ready 'reject-qp-transition)))))))))

(def (federation-session-snapshot (fsess : staging-federation-session)) => :list
  (using (fs fsess :- staging-federation-session)
    `((local-did . ,fs.local-did)
      (auth-dispatch-ok . ,(%fs-sum fs.auth-dispatch-ok-af))
      (auth-dispatch-reject-unauth . ,(atomic-fxbox-ref fs.auth-reject-unauth-af (memory-order acquire)))
      (auth-dispatch-reject-revoked . ,(atomic-fxbox-ref fs.auth-reject-revoked-af (memory-order acquire)))
      (auth-dispatch-reject-hw . ,(atomic-fxbox-ref fs.auth-reject-hardware-af (memory-order acquire)))
      (sigma-checkpoint-reject-auth . ,(atomic-fxbox-ref fs.sigma-reject-auth-af (memory-order acquire)))
      (failover-cascades . ,(atomic-fxbox-ref fs.failover-cascades-af (memory-order acquire)))
      (revocation-waves . ,(atomic-fxbox-ref fs.revocation-waves-af (memory-order acquire)))
      (control-plane . ,(staging-control-plane-snapshot fs.control-plane))
      (coordinator . ,(pd-staging-coordinator-stats fs.coordinator)))))
