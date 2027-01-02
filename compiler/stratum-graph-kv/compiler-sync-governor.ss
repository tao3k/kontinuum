;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Compiler Epistemic Sync Governor
;;; (`compiler/stratum-graph-kv/compiler-sync-governor.ss`).
;;;
;;; Formal Feature Name:        'compiler-sync-governor
;;; Formal Implementation Name: 'native-actor-sync-governed-compiler-epistemic-plane
;;;
;;; Single-authority governance coordinator unifying all synchronized compiler
;;; planes (`compiler/stratum-graph-kv/`, `compiler/evolution/`,
;;; `compiler/ascent-scheduler/`, and `compiler/extension-registry/`) directly
;;; on native Gerbil Actor, `:std/sync/atomic`, and `completion-gate` with zero
;;; raw unguarded locks, zero C/FFI imports, zero `Any` types, and zero upward
;;; `server/` dependencies.

(import :std/sync/atomic
        (only-in :clan/poo/object .cc .def .mix .o .@)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects)

(export
  +compiler-sync-memo-cap+
  +compiler-sync-max-lock-depth+
  compiler-sync-epoch-publish-admitted?
  compiler-sync-memo-insert-admitted?
  compiler-sync-fifo-size-after-insert
  compiler-sync-oracle-read-tear-free?
  compiler-sync-graph-node-admitted?
  compiler-sync-plan-admitted?
  compiler-sync-policy-snapshot
  CompilerSyncAlistType
  CompilerEpistemicSyncContract
  CompilerSyncGovernorCoordinator.
  derive-compiler-sync-governor)

(def +compiler-sync-memo-cap+       64)
(def +compiler-sync-max-lock-depth+ 1)

;; Release-before-advance EpochStore publication admission.
(def (compiler-sync-epoch-publish-admitted? (healthy? : :boolean)
                                            (expected-epoch : :fixnum)
                                            (current-epoch : :fixnum)
                                            (free-cells : :fixnum)
                                            (extra-ws : :fixnum)
                                            (peer-reserve : :fixnum)
                                            (peer-protected? : :boolean)) => :boolean
  (and healthy?
       (fx>= current-epoch 0)
       (fx= expected-epoch current-epoch)
       (fx>= extra-ws 0)
       (fx>= free-cells 0)
       (fx>= peer-reserve 0)
       (if peer-protected?
         (fx>= (fx- free-cells extra-ws) peer-reserve)
         (fx>= (fx- free-cells extra-ws) 0))))

;; Monotonic reset-epoch fence rejecting stale post-reset Datalog memo inserts.
(def (compiler-sync-memo-insert-admitted? (observed-epoch : :fixnum)
                                          (current-epoch : :fixnum)) => :boolean
  (and (fx>= current-epoch 0)
       (fx= observed-epoch current-epoch)))

;; Bounded single-entry FIFO memo capacity evolution (zero full-table wipe cliff).
(def (compiler-sync-fifo-size-after-insert (cur-size : :fixnum)
                                           (cap : :fixnum := +compiler-sync-memo-cap+)
                                           (already-present? : :boolean := #f)) => :fixnum
  (let ((eff-cap (fxmax 1 cap))
        (eff-sz  (fxmax 0 cur-size)))
    (cond
      (already-present? (fxmin eff-sz eff-cap))
      ((fx< eff-sz eff-cap) (fx+ eff-sz 1))
      (else eff-cap))))

;; Acquire/release lazy-once compiler Ascent oracle visibility check.
(def (compiler-sync-oracle-read-tear-free? (built? : :boolean)
                                           (published-release? : :boolean)) => :boolean
  (or (not published-release?) built?))

;; Fail-closed C4 graph node admission (blocks negative stratum/version and self-supersede).
(def (compiler-sync-graph-node-admitted? (version : :fixnum)
                                         (stratum : :fixnum)
                                         (self-supersedes? : :boolean)) => :boolean
  (and (fx>= version 0)
       (fx>= stratum 0)
       (not self-supersedes?)))

;; Native plan execution admission requiring positive batch size and Quint verification.
(def (compiler-sync-plan-admitted? (batch-size : :fixnum)
                                          (quint-verified? : :boolean)) => :boolean
  (and (fx> batch-size 0) quint-verified?))

(def (compiler-sync-policy-snapshot) => :list
  (list (cons 'authority 'compiler-epistemic-sync-governor)
        (cons 'raw-compiler-mutexes 0)
        (cons 'raw-non-server-mutexes 0)
        (cons 'memo-cap +compiler-sync-memo-cap+)
        (cons 'max-lock-depth +compiler-sync-max-lock-depth+)
        (cons 'handle-published-before-epoch-advance? #t)
        (cons 'wait-free-memo-hit-snapshot? #t)
        (cons 'reset-epoch-fenced-memo? #t)
        (cons 'single-entry-fifo-eviction? #t)
        (cons 'length-prefixed-injective-edb-key? #t)
        (cons 'acquire-release-compiler-oracles? #t)
        (cons 'unwind-safe-native-plan-cleanup? #t)))

(define-type (CompilerSyncAlistType @ Type.)
  .element?: list?)

(define-type CompilerEpistemicSyncContract
  (.cc (.mix (Record feature-name: [Symbol]
                     implementation-name: [Symbol]
                     complexity-class: [Symbol]
                     zero-ffi?: [(Exactly #t)]
                     memo-cap: [Integer]
                     max-lock-depth: [Integer]
                     describe: [(.cc Function. inputs: [] outputs: [CompilerSyncAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Bool])]
                     admissible?: [(.cc Function. inputs: [Object] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [CompilerSyncAlistType])]
                     diagnostics: [(.cc Function. inputs: [] outputs: [CompilerSyncAlistType])]
                     execute: [(.cc Function. inputs: [Object] outputs: [Object])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [Object])]
                     epoch-publish-admitted?: [(.cc Function. inputs: [Bool Integer Integer Integer Integer Integer Bool] outputs: [Bool])]
                     memo-insert-admitted?: [(.cc Function. inputs: [Integer Integer] outputs: [Bool])]
                     fifo-size-after-insert: [(.cc Function. inputs: [Integer Integer Bool] outputs: [Integer])]
                     oracle-read-tear-free?: [(.cc Function. inputs: [Bool Bool] outputs: [Bool])]
                     graph-node-admitted?: [(.cc Function. inputs: [Integer Integer Bool] outputs: [Bool])]
                     native-plan-admitted?: [(.cc Function. inputs: [Integer Bool] outputs: [Bool])]
                     policy-snapshot: [(.cc Function. inputs: [] outputs: [CompilerSyncAlistType])])
             EngineProtocolContract)
       identity: 'compiler/stratum-graph-kv/compiler-sync-governor-contract
       sealed: #t))

(.def (CompilerSyncGovernorCoordinator. @ [AlgorithmEngineBase.])
  feature-name: 'compiler-sync-governor
  implementation-name: 'native-actor-sync-governed-compiler-epistemic-plane
  complexity-class: 'O-const-compiler-sync-governance
  zero-ffi?: #t
  memo-cap: +compiler-sync-memo-cap+
  max-lock-depth: +compiler-sync-max-lock-depth+
  epoch-publish-admitted?: (lambda (h? exp cur free extra res prot?)
                             (compiler-sync-epoch-publish-admitted? h? exp cur free extra res prot?))
  memo-insert-admitted?: (lambda (obs cur)
                           (compiler-sync-memo-insert-admitted? obs cur))
  fifo-size-after-insert: (lambda (sz cap pres?)
                            (compiler-sync-fifo-size-after-insert sz cap pres?))
  oracle-read-tear-free?: (lambda (built? pub?)
                            (compiler-sync-oracle-read-tear-free? built? pub?))
  graph-node-admitted?: (lambda (ver st self?)
                          (compiler-sync-graph-node-admitted? ver st self?))
  native-plan-admitted?: (lambda (bs qok?)
                           (compiler-sync-plan-admitted? bs qok?))
  policy-snapshot: (lambda () (compiler-sync-policy-snapshot)))

(def (derive-compiler-sync-governor (overrides :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overrides CompilerSyncGovernorCoordinator.)))
    (unless (element? CompilerEpistemicSyncContract derived)
      (error "derive-compiler-sync-governor: derived prototype violates sealed CompilerEpistemicSyncContract"
             derived))
    derived))

(def (%csync-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype CompilerSyncGovernorCoordinator.)) ctx)
  (qualifier contract-and)
  (let ((raw-mu  (%csync-ctx-get ctx 'raw-compiler-mutexes 0))
        (depth   (%csync-ctx-get ctx 'max-lock-depth +compiler-sync-max-lock-depth+))
        (wf?     (%csync-ctx-get ctx 'wait-free-memo-hits? #t))
        (fenced? (%csync-ctx-get ctx 'oracle-acquire-release? #t)))
    (and (fixnum? raw-mu) (fx= raw-mu 0)
         (fixnum? depth) (fx>= depth 0) (fx<= depth +compiler-sync-max-lock-depth+)
         (boolean? wf?) wf?
         (boolean? fenced?) fenced?)))

(defmethod/tracked (engine-capabilities (eng (prototype CompilerSyncGovernorCoordinator.)))
  (qualifier policy-append)
  '(zero-raw-compiler-mutexes
    zero-raw-non-server-stack-mutexes
    release-before-advance-epoch-handle
    wait-free-immutable-memo-snapshot
    reset-epoch-fenced-memo-insert
    bounded-single-entry-fifo-eviction
    length-prefixed-injective-edb-key
    acquire-release-compiler-ascent-oracles
    owned-mutex-scheduler-wait-free-query
    unwind-safe-native-plan-cleanup))

(defmethod/tracked (engine-specialize (eng (prototype CompilerSyncGovernorCoordinator.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . wait-free-atomic-snapshot-memo-and-epoch-read)
    (wait-free-memo-hits? . #t)
    (length-prefixed-key? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype CompilerSyncGovernorCoordinator.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  '((strategy . reset-fenced-fifo-memo-and-unwind-safe-plan-cleanup)
    (single-entry-fifo-eviction? . #t)
    (unwind-safe-native-cleanup? . #t)))
