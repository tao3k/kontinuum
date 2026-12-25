;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; EngineActor Companion Binary Fast-Lanes (`server/actor-protocol/engine-direct-lanes.ss`):
;;;   - `<aname>/kv`   : Bit-31 striped raw KV-slab AND Bit-30 same-host `MAP_SHARED`
;;;                      `SHM_SLAB_DESC` sink (pins + verifies hardware CRC32C-64
;;;                      off-heap with zero `u8vector` copy; auto-recycles on
;;;                      consume / disconnect / abort / late arrival / stop).
;;;   - `<aname>/ctrl` : Bit-30 zero-serde Lane-0 hot control actor (`HEALTH`,
;;;                      `CANCEL_RACE_EPOCH`, `FACT_RETRACT`, `WATCH_PROBE`,
;;;                      `EXPERT_HINT`) plus typed client helpers.

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/expert-mesh/directory
        :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/stage
        :tao3k/kontinuum/server/actor-protocol/tree-repair-actor
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export engine-shm-audit-rejects
        engine-companion-teardown-fault-count
        reset-engine-companion-teardown-fault-count!
        spawn-engine-kv-sink!
        spawn-engine-ctrl-fast-lane!
        stop-engine-companion-thread!
        engine-actor-fast-health!
        engine-actor-fast-cancel-race!
        engine-actor-fast-fact-retract!
        engine-actor-fast-watch-probe!
        engine-actor-fast-expert-hint!)

(def *engine-shm-audit-rejects* (make-atomic-fxbox 0))
(def *engine-companion-teardown-faults* (make-atomic-fxbox 0))

(def (engine-shm-audit-rejects) => :fixnum
  (atomic-fxbox-ref *engine-shm-audit-rejects* (memory-order acquire)))

(def (engine-companion-teardown-fault-count) => :fixnum
  (:- (atomic-fxbox-ref *engine-companion-teardown-faults* (memory-order acquire)) :fixnum))

(def (reset-engine-companion-teardown-fault-count!) => :void
  (atomic-fxbox-set! *engine-companion-teardown-faults* 0 (memory-order release))
  (void))

(def (%engine-companion-teardown-step! (thunk : :procedure)) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! *engine-companion-teardown-faults* 1 (memory-order relaxed))
      (void))
    (lambda ()
      (thunk)
      (void))))

(def (spawn-engine-kv-sink! (eff-host : ActorHost) (aname : :string)
                            (stage-id : :string) (audit-0ulp? : :boolean)
                            (shm-ring :? shm-slab-ring := #f))
  (when shm-ring
    (let ((sr (:- shm-ring shm-slab-ring)))
      (pd-slab-stage-bind-release-hook! stage-id
        (lambda (it)
          (when (and (vector? it) (fx>= (vector-length it) 2)
                     (eq? (vector-ref it 0) 'shm-pinned))
            (shm-ring-unpin! sr (:- (vector-ref it 1) :fixnum) +shm-unpin-recycle+))))))
  (let* ((rdy (make-completion 'engine-kv-sink-ready))
         (th (spawn-actor
               (lambda ()
                 (actor-local-state)
                 (parameterize ((current-actor-host eff-host))
                   (ActorHost-register! eff-host (string-append aname "/kv"))
                   (completion-try-post! rdy #t)
                   (let ((handle-kv!
                          (lambda (msg)
                            (cond
                             ((raw-slab-message? msg)
                              (pd-slab-stage-put!
                                stage-id (raw-slab-peer-did msg)
                                (raw-slab-stream-id msg) (raw-slab-block-idx msg)
                                (raw-slab-bytes msg)))
                             ((and shm-ring (fast-rpc-message? msg)
                                   (fx= (fast-rpc-opcode msg) +frpc-op-shm-slab-desc+))
                              (let* ((sr   (:- shm-ring shm-slab-ring))
                                     (desc (:- (fast-rpc-payload msg) :vector)))
                                (let-values (((ok? sl) (shm-ring-pin-and-verify!
                                                         sr desc audit-0ulp?: audit-0ulp?)))
                                  (if ok?
                                    (pd-slab-stage-put-item!
                                      stage-id (fast-rpc-peer-did msg)
                                      (shm-desc-stream-id desc) (shm-desc-block-idx desc)
                                      (vector 'shm-pinned sl (shm-desc-epoch desc)
                                              (shm-desc-byte-len desc) (shm-desc-digest64 desc))
                                      (shm-desc-byte-len desc) shm?: #t)
                                    (atomic-fxbox-fetch-add! *engine-shm-audit-rejects* 1
                                                             (memory-order relaxed))))))
                             ((and shm-ring (fast-rpc-message? msg)
                                   (fx= (fast-rpc-opcode msg) +frpc-op-shm-slab-desc-batch+))
                              (let* ((sr  (:- shm-ring shm-slab-ring))
                                     (b   (:- (fast-rpc-payload msg) :vector))
                                     (rid (shm-batch-region-id b))
                                     (sid (shm-batch-stream-id b))
                                     (cnt (shm-batch-count b))
                                     (u64 (shm-batch-u64 b))
                                     (pd  (fast-rpc-peer-did msg)))
                                (let blp ((i 0))
                                  (when (fx< i cnt)
                                    (let* ((k    (fx* i 4))
                                           (ep   (u64vector-ref u64 k))
                                           (slbl (u64vector-ref u64 (fx+ k 1)))
                                           (dig  (u64vector-ref u64 (fx+ k 2)))
                                           (bidx (:- (bitwise-and (u64vector-ref u64 (fx+ k 3)) #xffffffff) :fixnum))
                                           (sl   (:- (bitwise-and (arithmetic-shift slbl -32) #xffffffff) :fixnum))
                                           (bl   (:- (bitwise-and slbl #xffffffff) :fixnum))
                                           (desc (vector ep rid sl 0 bl dig sid bidx)))
                                      (let-values (((ok? psl) (shm-ring-pin-and-verify! sr desc audit-0ulp?: audit-0ulp?)))
                                        (if ok?
                                          (pd-slab-stage-put-item!
                                            stage-id pd sid bidx
                                            (vector 'shm-pinned psl ep bl dig) bl shm?: #t)
                                          (atomic-fxbox-fetch-add! *engine-shm-audit-rejects* 1
                                                                   (memory-order relaxed)))))
                                    (blp (fx+ i 1))))))))))
                     (let kv-lp ()
                       (let ((msg (mailbox-take-deadline! #f)))
                         (unless (eq? msg 'stop)
                           (handle-kv! msg)
                           (let burst ()
                             (let ((m2 (mailbox-take-nonblocking!)))
                               (cond
                                ((eq? m2 mailbox-empty) (kv-lp))
                                ((eq? m2 'stop) (void))
                                (else
                                 (handle-kv! m2)
                                 (burst)))))))))))
               '() (list 'kont-kv-sink aname) #f)))
    (completion-wait! rdy)
    th))

(def (spawn-engine-ctrl-fast-lane! (eff-host : ActorHost) (aname : :string)
                                   rpc-calls-box
                                   (ehost-opt :? ensemble-actor-host := #f)
                                   (expert-dir :? expert-mesh-directory := #f))
  (let* ((rdy (make-completion 'engine-ctrl-ready))
         (th (spawn-actor
               (lambda ()
                 (actor-local-state)
                 (parameterize ((current-actor-host eff-host))
                   (ActorHost-register! eff-host (string-append aname "/ctrl"))
                   (completion-try-post! rdy #t)
                   (let clp ()
                     (let ((msg (mailbox-take-deadline! #f)))
                       (unless (eq? msg 'stop)
                         (when (fast-rpc-message? msg)
                           (let ((op   (fast-rpc-opcode msg))
                                 (req? (fx= (fast-rpc-flags msg) +frpc-flag-req+))
                                 (sq   (fast-rpc-seqno msg))
                                 (pl   (fast-rpc-payload msg)))
                             (atomic-fxbox-fetch-add! rpc-calls-box 1 (memory-order relaxed))
                             (cond
                              ((fx= op +frpc-op-health+)
                               (when (and req? ehost-opt)
                                 (ensemble-host-reply-fast-rpc! ehost-opt msg (encode-fast-rpc-reply-ok sq 1))))
                              ((fx= op +frpc-op-cancel-race-epoch+)
                               (let* ((pv  (:- pl :vector))
                                      (ok? (cancel-tree-race! (:- (vector-ref pv 1) :string)
                                                              (:- (vector-ref pv 0) :fixnum))))
                                 (when (and req? ehost-opt)
                                   (ensemble-host-reply-fast-rpc!
                                     ehost-opt msg (encode-fast-rpc-reply-ok sq (if ok? 1 0))))))
                              ((fx= op +frpc-op-fact-retract+)
                               (let* ((pv  (:- pl :vector))
                                      (reg (default-continuation-registry)))
                                 (let-values (((decs _imm _m)
                                               (registry-invalidate-facts-fast!
                                                 reg (:- (vector-ref pv 1) :list)
                                                 (and (vector-ref pv 0) #t))))
                                   (when (and req? ehost-opt)
                                     (ensemble-host-reply-fast-rpc!
                                       ehost-opt msg (encode-fast-rpc-reply-ok sq (length decs)))))))
                              ((fx= op +frpc-op-watch-probe+)
                               (let ((w? (registry-watches-fact? (default-continuation-registry) (:- pl :string))))
                                 (when (and req? ehost-opt)
                                   (ensemble-host-reply-fast-rpc!
                                     ehost-opt msg (encode-fast-rpc-reply-ok sq (if w? 1 0))))))
                              ((and (fx= op +frpc-op-expert-hint+) expert-dir)
                               (let ((ap? (expert-mesh-apply-hint! (:- expert-dir expert-mesh-directory)
                                                                   (:- pl :vector))))
                                 (when (and req? ehost-opt)
                                   (ensemble-host-reply-fast-rpc!
                                     ehost-opt msg (encode-fast-rpc-reply-ok sq (if ap? 1 0)))))))))
                         (clp))))))
               '() (list 'kont-ctrl-fast aname) #f)))
    (completion-wait! rdy)
    th))

(def (stop-engine-companion-thread! th) => :void
  (when th
    (%engine-companion-teardown-step! (lambda () (thread-send-fast! th 'stop)))
    (%engine-companion-teardown-step! (lambda () (host-thread-join! th 1.0))))
  (void))

;; --- Bit-30 zero-serde client helpers targeting `<aname>/ctrl` on Lane 0 ---

(def (%ctrl-name (aname : :string)) => :string (string-append aname "/ctrl"))

(def (engine-actor-fast-health! (eh : ensemble-actor-host) (peer-did : :string)
                                (aname : :string := "kontinuum-engine"))
  (ensemble-host-call-fast-rpc! eh peer-did
    (lambda (sq) (encode-fast-rpc-health (%ctrl-name aname) sq +frpc-flag-req+))))

(def (engine-actor-fast-cancel-race! (eh : ensemble-actor-host) (peer-did : :string)
                                     (race-id : :string) cancel-epoch
                                     actor-name: (aname : :string := "kontinuum-engine")
                                     sync?: (sync? : :boolean := #f))
  (if sync?
    (ensemble-host-call-fast-rpc! eh peer-did
      (lambda (sq) (encode-fast-rpc-cancel-race (%ctrl-name aname) cancel-epoch race-id sq +frpc-flag-req+)))
    (ensemble-host-send-fast-rpc! eh peer-did
      (encode-fast-rpc-cancel-race (%ctrl-name aname) cancel-epoch race-id 0 +frpc-flag-oneway+))))

(def (engine-actor-fast-fact-retract! (eh : ensemble-actor-host) (peer-did : :string)
                                      (roots : :list) (auto-abort? : :boolean := #f)
                                      actor-name: (aname : :string := "kontinuum-engine")
                                      sync?: (sync? : :boolean := #t))
  (if sync?
    (ensemble-host-call-fast-rpc! eh peer-did
      (lambda (sq) (encode-fast-rpc-fact-retract (%ctrl-name aname) auto-abort? roots sq +frpc-flag-req+)))
    (ensemble-host-send-fast-rpc! eh peer-did
      (encode-fast-rpc-fact-retract (%ctrl-name aname) auto-abort? roots 0 +frpc-flag-oneway+))))

(def (engine-actor-fast-watch-probe! (eh : ensemble-actor-host) (peer-did : :string)
                                     (key : :string)
                                     actor-name: (aname : :string := "kontinuum-engine"))
  (ensemble-host-call-fast-rpc! eh peer-did
    (lambda (sq) (encode-fast-rpc-watch-probe (%ctrl-name aname) key sq +frpc-flag-req+))))

(def (engine-actor-fast-expert-hint! (eh : ensemble-actor-host) (peer-did : :string)
                                     (model-id : :string) (layer : :fixnum) (expert-id : :fixnum)
                                     (adr74-state : :fixnum) epoch (node-id : :string)
                                     actor-name: (aname : :string := "kontinuum-engine")
                                     sync?: (sync? : :boolean := #f))
  (if sync?
    (ensemble-host-call-fast-rpc! eh peer-did
      (lambda (sq) (encode-fast-rpc-expert-hint (%ctrl-name aname) model-id layer expert-id
                                                adr74-state epoch node-id sq +frpc-flag-req+)))
    (ensemble-host-send-fast-rpc! eh peer-did
      (encode-fast-rpc-expert-hint (%ctrl-name aname) model-id layer expert-id
                                   adr74-state epoch node-id 0 +frpc-flag-oneway+))))
