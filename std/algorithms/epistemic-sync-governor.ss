;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Std Epistemic Sync Governor
;;; (`std/algorithms/epistemic-sync-governor.ss`).
;;;
;;; Formal Feature Name:        'epistemic-sync-governor
;;; Formal Implementation Name: 'native-actor-sync-governed-std-epistemic-plane
;;;
;;; Single-authority governance coordinator unifying the synchronized
;;; standard-library epistemic planes directly on native Gerbil Actor and
;;; `:std/sync` (`atomic`, `mutex-guard`, `threads`) with zero raw unguarded locks,
;;; zero C/FFI imports, zero `Any` types, and zero upward `runtime/`/`server/`
;;; dependencies.

(import :std/sync/atomic
        :std/sync/mutex-guard
        (only-in :clan/poo/object .cc .def .mix .o .@)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        "latent-micro-propagator.ss"
        "epistemic-tlb-slab.ss"
        "content-packstore.ss"
        "epistemic-slab-packstore.ss"
        "epistemic-decision-packstore.ss"
        "residency-vm.ss"
        "epistemic-fabric-governor.ss"
        "epistemic-state-algebra.ss")

(export
  +std-sync-dir-lock-stripes+
  +std-sync-max-file-bytes+
  std-epistemic-sync-pack-read-admitted?
  std-epistemic-sync-pack-write-admitted?
  std-epistemic-sync-vm-slot-admitted?
  std-epistemic-sync-vm-budget-admitted?
  std-epistemic-sync-stripe-index
  std-epistemic-sync-policy-snapshot
  StdSyncAlistType
  StdEpistemicSyncContract
  EpistemicSyncGovernorCoordinator.
  derive-epistemic-sync-governor)

(def +std-sync-dir-lock-stripes+ 64)
(def +std-sync-max-file-bytes+   67108864)

;; Fail-closed regular-file and bounded-size read admission predicate.
(def (std-epistemic-sync-pack-read-admitted? (regular? : :boolean)
                                             (byte-len : :fixnum)
                                             (max-bytes : :fixnum := +std-sync-max-file-bytes+)) => :boolean
  (and regular?
       (fx>= byte-len 0)
       (fx> max-bytes 0)
       (fx<= byte-len max-bytes)))

;; Fail-closed atomic write target admission (blocks symlink/non-regular overwrite).
(def (std-epistemic-sync-pack-write-admitted? (exists? : :boolean)
                                              (regular? : :boolean)) => :boolean
  (or (not exists?) regular?))

;; Fail-closed residency VM slot geometry admission (rejects negative offsets).
(def (std-epistemic-sync-vm-slot-admitted? (closed? : :boolean)
                                           (file-off : :fixnum)
                                           (byte-len : :fixnum)
                                           (shard-len : :fixnum)) => :boolean
  (and (not closed?)
       (fx>= file-off 0)
       (fx> byte-len 0)
       (fx<= (+ file-off byte-len) shard-len)))

;; Fail-closed residency VM budget admission (rejects negative budgets, allows zero).
(def (std-epistemic-sync-vm-budget-admitted? (closed? : :boolean)
                                             (new-budget : :fixnum)) => :boolean
  (and (not closed?)
       (fx>= new-budget 0)))

;; Fixed-stripe lock index mapper guaranteeing O(1) bounded stripe selection.
(def (std-epistemic-sync-stripe-index (hash-val : :fixnum)
                                      (stripes : :fixnum := +std-sync-dir-lock-stripes+)) => :fixnum
  (if (fx<= stripes 0)
    0
    (fxmodulo (fxabs hash-val) stripes)))

(def (std-epistemic-sync-policy-snapshot) => :list
  (list (cons 'authority 'std-epistemic-sync-governor)
        (cons 'raw-std-mutexes 0)
        (cons 'dir-lock-stripes +std-sync-dir-lock-stripes+)
        (cons 'max-pack-file-bytes +std-sync-max-file-bytes+)
        (cons 'overlap-once-closed? #t)
        (cons 'tlb-cas-seqlock? #t)
        (cons 'off-lock-vm-stats? #t)
        (cons 'drained-exact-once-close? #t)))

(define-type (StdSyncAlistType @ Type.)
  .element?: list?)

(define-type StdEpistemicSyncContract
  (.cc (.mix (Record feature-name: [Symbol]
                     implementation-name: [Symbol]
                     complexity-class: [Symbol]
                     zero-ffi?: [(Exactly #t)]
                     dir-lock-stripes: [Integer]
                     max-file-bytes: [Integer]
                     describe: [(.cc Function. inputs: [] outputs: [StdSyncAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Bool])]
                     admissible?: [(.cc Function. inputs: [Object] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [StdSyncAlistType])]
                     diagnostics: [(.cc Function. inputs: [] outputs: [StdSyncAlistType])]
                     execute: [(.cc Function. inputs: [Object] outputs: [Object])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [Object])]
                     pack-read-admitted?: [(.cc Function. inputs: [Bool Integer Integer] outputs: [Bool])]
                     pack-write-admitted?: [(.cc Function. inputs: [Bool Bool] outputs: [Bool])]
                     vm-slot-admitted?: [(.cc Function. inputs: [Bool Integer Integer Integer] outputs: [Bool])]
                     vm-budget-admitted?: [(.cc Function. inputs: [Bool Integer] outputs: [Bool])]
                     stripe-index: [(.cc Function. inputs: [Integer Integer] outputs: [Integer])]
                     policy-snapshot: [(.cc Function. inputs: [] outputs: [StdSyncAlistType])])
             EngineProtocolContract)
       identity: 'std/algorithms/epistemic-sync-governor-contract
       sealed: #t))

(.def (EpistemicSyncGovernorCoordinator. @ [AlgorithmEngineBase.])
  feature-name: 'epistemic-sync-governor
  implementation-name: 'native-actor-sync-governed-std-epistemic-plane
  complexity-class: 'O-const-sync-governance
  zero-ffi?: #t
  dir-lock-stripes: +std-sync-dir-lock-stripes+
  max-file-bytes: +std-sync-max-file-bytes+
  pack-read-admitted?: (lambda (reg? len maxb)
                         (std-epistemic-sync-pack-read-admitted? reg? len maxb))
  pack-write-admitted?: (lambda (ex? reg?)
                          (std-epistemic-sync-pack-write-admitted? ex? reg?))
  vm-slot-admitted?: (lambda (closed? off len slen)
                       (std-epistemic-sync-vm-slot-admitted? closed? off len slen))
  vm-budget-admitted?: (lambda (closed? nb)
                         (std-epistemic-sync-vm-budget-admitted? closed? nb))
  stripe-index: (lambda (h stripes)
                  (std-epistemic-sync-stripe-index h stripes))
  policy-snapshot: (lambda () (std-epistemic-sync-policy-snapshot)))

(def (derive-epistemic-sync-governor (overrides :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overrides EpistemicSyncGovernorCoordinator.)))
    (unless (element? StdEpistemicSyncContract derived)
      (error "derive-epistemic-sync-governor: derived prototype violates sealed StdEpistemicSyncContract"
             derived))
    derived))

(def (%sync-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EpistemicSyncGovernorCoordinator.)) ctx)
  (qualifier contract-and)
  (let ((raw-mu  (%sync-ctx-get ctx 'raw-std-mutexes 0))
        (stripes (%sync-ctx-get ctx 'dir-lock-stripes +std-sync-dir-lock-stripes+))
        (depth   (%sync-ctx-get ctx 'max-lock-depth 1))
        (fenced? (%sync-ctx-get ctx 'seqlock-fenced? #t)))
    (and (fixnum? raw-mu) (fx= raw-mu 0)
         (fixnum? stripes) (fx> stripes 0) (fx<= stripes +std-sync-dir-lock-stripes+)
         (fixnum? depth) (fx<= depth 1)
         (boolean? fenced?) fenced?)))

(defmethod/tracked (engine-capabilities (eng (prototype EpistemicSyncGovernorCoordinator.)))
  (qualifier policy-append)
  '(zero-raw-std-mutexes
    overlap-actor-once-closed-latch
    tlb-lockfree-cas-seqlock
    fixed-stripe-packstore-commits
    no-follow-bounded-packstore-io
    off-lock-residency-vm-stats
    drained-exact-once-slab-close
    escape-safe-bundle-activation))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicSyncGovernorCoordinator.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . wait-free-seqlock-fast-probe-with-atomic-staging)
    (off-lock-callbacks? . #t)
    (acquire-release-fences? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicSyncGovernorCoordinator.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  '((strategy . drained-exact-once-close-with-strict-cas-exclusion)
    (once-closed-overlap-latch? . #t)
    (no-follow-packstore-io? . #t)))
