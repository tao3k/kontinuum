;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Reasoning Epistemic Sync Governor
;;; (`reasoning/evolution/reasoning-sync-governor.ss`).
;;;
;;; Formal Feature Name:        'reasoning-sync-governor
;;; Formal Implementation Name: 'native-actor-sync-governed-reasoning-epistemic-plane
;;;
;;; Single-authority governance coordinator unifying all synchronized reasoning
;;; planes (`reasoning/evolution/`, `reasoning/lineage/`, and
;;; `reasoning/temporal-causality/`) directly on native Gerbil Actor and
;;; `:std/sync` (`atomic`, `channel`, `completion`, `mutex-guard`, `threads`)
;;; with zero raw unguarded locks, zero C/FFI imports, zero `Any` types, and
;;; zero upward `server/` dependencies.

(import :std/sync/atomic
        :std/sync/mutex-guard
        (only-in :clan/poo/object .cc .def .mix .o .@)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects)

(export
  +reasoning-sync-max-snapshot-bytes+
  +reasoning-sync-max-lock-depth+
  reasoning-sync-snapshot-read-admitted?
  reasoning-sync-snapshot-write-admitted?
  reasoning-sync-off-lock-apply-admitted?
  reasoning-sync-publish-budget-admitted?
  reasoning-sync-daemon-tick-admitted?
  reasoning-sync-oracle-read-tear-free?
  reasoning-sync-device-lease-admitted?
  reasoning-sync-policy-snapshot
  ReasoningSyncAlistType
  ReasoningEpistemicSyncContract
  ReasoningSyncGovernorCoordinator.
  derive-reasoning-sync-governor)

(def +reasoning-sync-max-snapshot-bytes+ 16777216) ;; 16 MiB fail-closed read ceiling
(def +reasoning-sync-max-lock-depth+     1)

;; Fail-closed regular-file and bounded-size snapshot/lineage read admission.
(def (reasoning-sync-snapshot-read-admitted? (regular? : :boolean)
                                             (byte-len : :fixnum)
                                             (max-bytes : :fixnum := +reasoning-sync-max-snapshot-bytes+)) => :boolean
  (and regular?
       (fx>= byte-len 0)
       (fx> max-bytes 0)
       (fx<= byte-len max-bytes)))

;; Fail-closed atomic write target admission (blocks symlink/non-regular overwrite).
(def (reasoning-sync-snapshot-write-admitted? (exists? : :boolean)
                                              (regular? : :boolean)) => :boolean
  (or (not exists?) regular?))

;; Flat depth-one lock discipline: user apply callbacks run strictly off-lock.
(def (reasoning-sync-off-lock-apply-admitted? (controller-lock-held? : :boolean)) => :boolean
  (not controller-lock-held?))

;; Evolution workspace cell conservation under optional peer reserve protection.
(def (reasoning-sync-publish-budget-admitted? (free-cells : :fixnum)
                                              (extra-cells : :fixnum)
                                              (peer-reserve : :fixnum)
                                              (peer-protected? : :boolean)) => :boolean
  (and (fx>= extra-cells 0)
       (fx>= free-cells 0)
       (fx>= peer-reserve 0)
       (if peer-protected?
         (fx>= (fx- free-cells extra-cells) peer-reserve)
         (fx>= (fx- free-cells extra-cells) 0))))

;; Monotonic once-stopped self-evolution daemon tick admission.
(def (reasoning-sync-daemon-tick-admitted? (stopped? : :boolean)
                                           (channel-closed? : :boolean)) => :boolean
  (and (not stopped?) (not channel-closed?)))

;; Acquire/release lazy-once Ascent oracle visibility check.
(def (reasoning-sync-oracle-read-tear-free? (built? : :boolean)
                                            (published-release? : :boolean)) => :boolean
  (or (not published-release?) built?))

;; Exclusive device-mount lease acquisition admission check.
(def (reasoning-sync-device-lease-admitted? (resident? : :boolean)
                                            (current-owner : :fixnum)
                                            (caller-id : :fixnum)) => :boolean
  (and resident? (fx= current-owner 0) (fx> caller-id 0)))

(def (reasoning-sync-policy-snapshot) => :list
  (list (cons 'authority 'reasoning-epistemic-sync-governor)
        (cons 'raw-reasoning-mutexes 0)
        (cons 'max-snapshot-bytes +reasoning-sync-max-snapshot-bytes+)
        (cons 'max-lock-depth +reasoning-sync-max-lock-depth+)
        (cons 'channel-drained-daemon? #t)
        (cons 'off-lock-apply-callback? #t)
        (cons 'prompt-abort-safe-federation-locks? #t)
        (cons 'acquire-release-oracle-publish? #t)
        (cons 'wait-free-think-effect-dispatch? #t)))

(define-type (ReasoningSyncAlistType @ Type.)
  .element?: list?)

(define-type ReasoningEpistemicSyncContract
  (.cc (.mix (Record feature-name: [Symbol]
                     implementation-name: [Symbol]
                     complexity-class: [Symbol]
                     zero-ffi?: [(Exactly #t)]
                     max-snapshot-bytes: [Integer]
                     max-lock-depth: [Integer]
                     describe: [(.cc Function. inputs: [] outputs: [ReasoningSyncAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Bool])]
                     admissible?: [(.cc Function. inputs: [Object] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [ReasoningSyncAlistType])]
                     diagnostics: [(.cc Function. inputs: [] outputs: [ReasoningSyncAlistType])]
                     execute: [(.cc Function. inputs: [Object] outputs: [Object])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [Object])]
                     snapshot-read-admitted?: [(.cc Function. inputs: [Bool Integer Integer] outputs: [Bool])]
                     snapshot-write-admitted?: [(.cc Function. inputs: [Bool Bool] outputs: [Bool])]
                     off-lock-apply-admitted?: [(.cc Function. inputs: [Bool] outputs: [Bool])]
                     publish-budget-admitted?: [(.cc Function. inputs: [Integer Integer Integer Bool] outputs: [Bool])]
                     daemon-tick-admitted?: [(.cc Function. inputs: [Bool Bool] outputs: [Bool])]
                     oracle-read-tear-free?: [(.cc Function. inputs: [Bool Bool] outputs: [Bool])]
                     device-lease-admitted?: [(.cc Function. inputs: [Bool Integer Integer] outputs: [Bool])]
                     policy-snapshot: [(.cc Function. inputs: [] outputs: [ReasoningSyncAlistType])])
             EngineProtocolContract)
       identity: 'reasoning/evolution/reasoning-sync-governor-contract
       sealed: #t))

(.def (ReasoningSyncGovernorCoordinator. @ [AlgorithmEngineBase.])
  feature-name: 'reasoning-sync-governor
  implementation-name: 'native-actor-sync-governed-reasoning-epistemic-plane
  complexity-class: 'O-const-sync-governance
  zero-ffi?: #t
  max-snapshot-bytes: +reasoning-sync-max-snapshot-bytes+
  max-lock-depth: +reasoning-sync-max-lock-depth+
  snapshot-read-admitted?: (lambda (reg? len maxb)
                             (reasoning-sync-snapshot-read-admitted? reg? len maxb))
  snapshot-write-admitted?: (lambda (ex? reg?)
                              (reasoning-sync-snapshot-write-admitted? ex? reg?))
  off-lock-apply-admitted?: (lambda (held?)
                              (reasoning-sync-off-lock-apply-admitted? held?))
  publish-budget-admitted?: (lambda (free extra res prot?)
                              (reasoning-sync-publish-budget-admitted? free extra res prot?))
  daemon-tick-admitted?: (lambda (stopped? closed?)
                           (reasoning-sync-daemon-tick-admitted? stopped? closed?))
  oracle-read-tear-free?: (lambda (built? pub?)
                            (reasoning-sync-oracle-read-tear-free? built? pub?))
  device-lease-admitted?: (lambda (res? own cid)
                            (reasoning-sync-device-lease-admitted? res? own cid))
  policy-snapshot: (lambda () (reasoning-sync-policy-snapshot)))

(def (derive-reasoning-sync-governor (overrides :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overrides ReasoningSyncGovernorCoordinator.)))
    (unless (element? ReasoningEpistemicSyncContract derived)
      (error "derive-reasoning-sync-governor: derived prototype violates sealed ReasoningEpistemicSyncContract"
             derived))
    derived))

(def (%rsync-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype ReasoningSyncGovernorCoordinator.)) ctx)
  (qualifier contract-and)
  (let ((raw-mu  (%rsync-ctx-get ctx 'raw-reasoning-mutexes 0))
        (depth   (%rsync-ctx-get ctx 'max-lock-depth +reasoning-sync-max-lock-depth+))
        (off?    (%rsync-ctx-get ctx 'off-lock-apply? #t))
        (fenced? (%rsync-ctx-get ctx 'oracle-acquire-release? #t)))
    (and (fixnum? raw-mu) (fx= raw-mu 0)
         (fixnum? depth) (fx<= depth +reasoning-sync-max-lock-depth+)
         (boolean? off?) off?
         (boolean? fenced?) fenced?)))

(defmethod/tracked (engine-capabilities (eng (prototype ReasoningSyncGovernorCoordinator.)))
  (qualifier policy-append)
  '(zero-raw-reasoning-mutexes
    unwind-safe-evolution-publish
    channel-drained-self-evolution-daemon
    off-lock-evolution-apply-callback
    no-follow-bounded-lineage-snapshot-io
    prompt-abort-safe-federation-locks
    acquire-release-ascent-oracle-publish
    wait-free-think-effect-dispatch
    escape-safe-device-lease-and-world-clone))

(defmethod/tracked (engine-specialize (eng (prototype ReasoningSyncGovernorCoordinator.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . wait-free-atomic-oracle-and-effect-dispatch)
    (off-lock-apply? . #t)
    (acquire-release-oracle-publish? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype ReasoningSyncGovernorCoordinator.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  '((strategy . channel-drained-daemon-and-prompt-safe-federation)
    (once-stopped-daemon-latch? . #t)
    (no-follow-snapshot-io? . #t)))
