;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Yuanxu POO scope contract for `Reasoning.evolution` (zero C/FFI).
(import (only-in :clan/poo/object .cc .@ force-object object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool String Symbol List Object)
        (only-in :clan/poo/number Integer)
        (only-in "engine.ss" evolution-engine?))

(declare (block) (standard-bindings) (extended-bindings))

(export ReasoningEvolutionEngineType
        ReasoningEvolutionHashType
        ReasoningEvolutionScopeType
        +reasoning-evolution-required-slot-count+
        reasoning-evolution-slot-known?
        reasoning-evolution-slot-required?
        reasoning-evolution-scope-hash-valid?
        reasoning-evolution-types-sealed?)

(define-type (ReasoningEvolutionEngineType @ Type.)
  .element?: evolution-engine?)

(define-type (ReasoningEvolutionHashType @ Type.)
  .element?: hash-table?)

(define-type ReasoningEvolutionScopeType
  (.cc (Record create-evolution-engine:
               [(.cc Function. inputs: [Integer Integer] outputs: [ReasoningEvolutionEngineType])]
               admissible-evolution-routes:
               [(.cc Function. inputs: [Symbol Bool Bool Bool Bool Bool] outputs: [(List Symbol)])]
               evolution-engine-epoch-snapshot:
               [(.cc Function. inputs: [ReasoningEvolutionEngineType] outputs: [ReasoningEvolutionHashType])]
               evolution-engine-reset-worker!:
               [(.cc Function. inputs: [ReasoningEvolutionEngineType] outputs: [ReasoningEvolutionHashType])]
               evolution-engine-admit!:
               [(.cc Function. inputs: [ReasoningEvolutionEngineType ReasoningEvolutionHashType] outputs: [ReasoningEvolutionHashType])]
               reasoning-sync-governor: [Object optional: #t])
       identity: 'reasoning-evolution/scope
       sealed: #t))

;; Eagerly materialize all concrete POO type descriptors for lock-free multicore checks.
(force-object ReasoningEvolutionEngineType)
(force-object ReasoningEvolutionHashType)
(force-object ReasoningEvolutionScopeType)

(def +reasoning-evolution-required-slot-count+ 5)
(def +reasoning-evolution-absent+ (gensym 're-absent))

(def +reasoning-evolution-required-slots+
  '(create-evolution-engine
    admissible-evolution-routes
    evolution-engine-epoch-snapshot
    evolution-engine-reset-worker!
    evolution-engine-admit!))

;; Load-time immutable O(1) slot registry: 'required vs 'optional.
(def +reasoning-evolution-slot-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s 'required))
              +reasoning-evolution-required-slots+)
    (hash-put! ht 'reasoning-sync-governor 'optional)
    ht))

(def (reasoning-evolution-slot-known? slot) => :boolean
  (and (symbol? slot) (hash-ref +reasoning-evolution-slot-lut+ slot #f) #t))

(def (reasoning-evolution-slot-required? slot) => :boolean
  (and (symbol? slot)
       (eq? (hash-ref +reasoning-evolution-slot-lut+ slot #f) 'required)))

;; Fail-closed O(1)-lookup sealed scope validator (zero dynamic POO reflection).
(def (reasoning-evolution-scope-hash-valid? h) => :boolean
  (if (not (hash-table? h))
    #f
    (let ((ok? #t))
      (hash-for-each
        (lambda (k v)
          (let ((role (and (symbol? k) (hash-ref +reasoning-evolution-slot-lut+ k #f))))
            (cond
              ((eq? role 'required)
               (unless (procedure? v) (set! ok? #f)))
              ((eq? role 'optional)
               (unless (object? v) (set! ok? #f)))
              (else (set! ok? #f)))))
        h)
      (and ok?
           (if (let lp ((xs +reasoning-evolution-required-slots+))
                 (cond
                   ((null? xs) #t)
                   ((eq? (hash-ref h (car xs) +reasoning-evolution-absent+)
                         +reasoning-evolution-absent+)
                    #f)
                   (else (lp (cdr xs)))))
             #t
             #f)))))

(def (reasoning-evolution-types-sealed?) => :boolean
  (and (object? ReasoningEvolutionEngineType)
       (object? ReasoningEvolutionHashType)
       (object? ReasoningEvolutionScopeType)
       (eq? (.@ ReasoningEvolutionScopeType identity) 'reasoning-evolution/scope)
       (eq? (.@ ReasoningEvolutionScopeType sealed) #t)
       (fx= (hash-length +reasoning-evolution-slot-lut+) 6)))
