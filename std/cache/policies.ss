;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Cache` Open CLOS-MOP Eviction, Admission, Teardown &
;;; Causal-Cone Policies with `defmethod/tracked` & Generation-Checked Dispatch
;;; (`std/cache/policies.ss`, Ceiling XXXVI).
;;;
;;; Architectural Properties:
;;;   - Strictly ZERO C/FFI imports.
;;;   - Uses `defmethod/tracked` + lock-free atomic-epoch dispatch
;;;     (`cache-entry-evictable-fast?`) so steady-state built-in policies run
;;;     unboxed (`0 B/op`) while tracked runtime method extensions atomically
;;;     invalidate the cache via `clos-bump-epoch!` (and cold-path barriers use
;;;     `clos-gen-cache-sync!`).

(import (only-in :clan/poo/mop .defgeneric clos-generic-generation)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/syntax
        :tao3k/kontinuum/std/protocols/objects
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-dual-channel-guard clos-dispatch-guard-coherent?)
        "types.ss")

(export
  +cache-u64-max+
  cache-entry-admissible?          cache-entry-admissible?$clos-generic
  cache-entry-evictable?           cache-entry-evictable?$clos-generic
  cache-entry-evictable-guarded?
  cache-select-victim              cache-select-victim$clos-generic
  cache-on-evict!                  cache-on-evict!$clos-generic
  cache-causal-cone-invalidates?   cache-causal-cone-invalidates?$clos-generic
  cache-entry-evictable-fast?
  cache-policy-evictable-gen-cache
  CachePolicyBase.
  LruEvictionPolicy.
  TtlFirstLruEvictionPolicy.
  PinProtectedLruPolicy.
  EpochWatermarkEvictionPolicy.)

(def +cache-u64-max+ #xFFFFFFFFFFFFFFFF)

;; ============================================================================
;; 1. Open CLOS-MOP Cache Admission, Eviction, Teardown & Causal-Cone Generics
;; ============================================================================

(.defgeneric cache-entry-admissible? (policy store key scope-tag now-ms)
  (method-combination contract-and))

(.defgeneric cache-entry-evictable? (policy entry now-ms)
  (method-combination contract-and))

(.defgeneric cache-select-victim (policy entries now-ms))

(.defgeneric cache-on-evict! (policy store key entry))

(.defgeneric cache-causal-cone-invalidates? (policy dirty-keys))

;; ============================================================================
;; 2. Extensible POO Eviction Policy Prototypes
;; ============================================================================

(define-poo-engine CachePolicyBase. ()
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'base-eviction-policy-prototype)
  (slots:
    policy-kind: 'base
    supports-pin?: #t
    supports-ttl?: #t
    supports-epoch?: #t))

(define-poo-engine LruEvictionPolicy. (CachePolicyBase.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'lru-eviction-policy)
  (slots:
    policy-kind: 'lru))

(define-poo-engine TtlFirstLruEvictionPolicy. (LruEvictionPolicy.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'ttl-first-lru-eviction-policy)
  (slots:
    policy-kind: 'ttl-first-lru))

(define-poo-engine PinProtectedLruPolicy. (LruEvictionPolicy.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'pin-and-ttl-protected-lru-policy)
  (slots:
    policy-kind: 'pin-protected-lru))

(define-poo-engine EpochWatermarkEvictionPolicy. (LruEvictionPolicy.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'epoch-watermark-eviction-policy)
  (slots:
    policy-kind: 'epoch-watermark))

;; ============================================================================
;; 3. Tracked CLOS-MOP Methods (`defmethod/tracked`) + Generation-Checked Fast Path
;; ============================================================================

;; Base `contract-and` eviction check: any entry with explicit `pins > 0`
;; or already marked `retired?` MUST NEVER be selected for eviction.
(defmethod/tracked (cache-entry-evictable? (p (prototype CachePolicyBase.)) entry now-ms)
  (qualifier (contract-and))
  (and (cache-entry? entry)
       (not (cache-entry-retired? entry))
       (fx<= (cache-entry-pins entry) 0)))

;; Pin-Protected policy additionally protects entries with an active TTL pin
;; (`now-ms < ttl-expire-ms`). Matches exact Radix Prefix Cache pin semantics.
(defmethod/tracked (cache-entry-evictable? (p (prototype PinProtectedLruPolicy.)) entry now-ms)
  (qualifier (contract-and))
  (let ((exp (cache-entry-ttl-expire-ms entry)))
    (or (<= exp 0) (>= now-ms exp))))

;; Capture CLOS generation immediately after built-in methods so any downstream
;; `.defmethod` or `defmethod/tracked` extension auto-invalidates the fast path.
(def %evictable-builtin-gen
  (clos-generic-generation cache-entry-evictable?$clos-generic))

(def %evictable-gen-cache
  (clos-gen-cache-create
    'cache-entry-evictable?
    (lambda (_gf cur-gen)
      (if (fx= cur-gen %evictable-builtin-gen)
        (lambda (p e now-ms)
          (cond
            ((or (eq? p LruEvictionPolicy.)
                 (eq? p TtlFirstLruEvictionPolicy.)
                 (eq? p EpochWatermarkEvictionPolicy.)
                 (eq? p CachePolicyBase.))
             (and (cache-entry? e)
                  (not (cache-entry-retired? e))
                  (fx<= (cache-entry-pins e) 0)))
            ((eq? p PinProtectedLruPolicy.)
             (and (cache-entry? e)
                  (not (cache-entry-retired? e))
                  (fx<= (cache-entry-pins e) 0)
                  (let ((exp (cache-entry-ttl-expire-ms e)))
                    (or (<= exp 0) (>= now-ms exp)))))
            (else (cache-entry-evictable? p e now-ms))))
        (lambda (p e now-ms)
          (cache-entry-evictable? p e now-ms))))))

(def %evictable-dual-guard
  (make-clos-dual-channel-guard 'cache-entry-evictable? cache-entry-evictable?$clos-generic))

(def (%cache-entry-evictable-core p e now-ms) => :boolean
  (cond
    ((or (eq? p LruEvictionPolicy.)
         (eq? p TtlFirstLruEvictionPolicy.)
         (eq? p EpochWatermarkEvictionPolicy.)
         (eq? p CachePolicyBase.))
     (and (cache-entry? e)
          (not (cache-entry-retired? e))
          (fx<= (cache-entry-pins e) 0)))
    ((eq? p PinProtectedLruPolicy.)
     (and (cache-entry? e)
          (not (cache-entry-retired? e))
          (fx<= (cache-entry-pins e) 0)
          (let ((exp (cache-entry-ttl-expire-ms e)))
            (or (<= exp 0) (>= now-ms exp)))))
    (else (and (cache-entry-evictable? p e now-ms) #t))))

(def (cache-entry-evictable-guarded? p e now-ms) => :boolean
  (if (clos-dispatch-guard-coherent? %evictable-dual-guard)
    (%cache-entry-evictable-core p e now-ms)
    (and (cache-entry-evictable? p e now-ms) #t)))

(def (cache-policy-evictable-gen-cache)
  %evictable-gen-cache)

(def (cache-entry-evictable-fast? p e now-ms) => :boolean
  (if (clos-dispatch-guard-coherent? %evictable-dual-guard)
    (if (clos-gen-cache-call-fast! %evictable-gen-cache p e now-ms) #t #f)
    (and (cache-entry-evictable? p e now-ms) #t)))

;; Base LRU victim selector: oldest `last-hit-ms` among all evictable entries.
(defmethod/tracked (cache-select-victim (p (prototype CachePolicyBase.)) entries now-ms)
  (let ((victim-k #f)
        (victim-e #f)
        (oldest   +cache-u64-max+))
    (hash-for-each
      (lambda (k e)
        (when (cache-entry-evictable-fast? p e now-ms)
          (let ((la (cache-entry-last-hit-ms e)))
            (when (or (not victim-e) (< la oldest))
              (set! oldest la)
              (set! victim-k k)
              (set! victim-e e)))))
      entries)
    (and victim-e (cons victim-k victim-e))))

;; TTL-First LRU selector: prefers expired entries (`ttl-expire-ms > 0` and
;; `now-ms >= ttl-expire-ms`) before evicting live LRU entries.
(defmethod/tracked (cache-select-victim (p (prototype TtlFirstLruEvictionPolicy.)) entries now-ms)
  (let ((exp-k #f) (exp-e #f) (exp-old +cache-u64-max+)
        (lru-k #f) (lru-e #f) (lru-old +cache-u64-max+))
    (hash-for-each
      (lambda (k e)
        (when (cache-entry-evictable-fast? p e now-ms)
          (let ((la  (cache-entry-last-hit-ms e))
                (tex (cache-entry-ttl-expire-ms e)))
            (if (and (> tex 0) (>= now-ms tex))
              (when (or (not exp-e) (< la exp-old))
                (set! exp-old la) (set! exp-k k) (set! exp-e e))
              (when (or (not lru-e) (< la lru-old))
                (set! lru-old la) (set! lru-k k) (set! lru-e e))))))
      entries)
    (cond
      (exp-e (cons exp-k exp-e))
      (lru-e (cons lru-k lru-e))
      (else #f))))

;; Epoch-Watermark selector: prefers smallest `epoch` first, breaking ties by LRU.
(defmethod/tracked (cache-select-victim (p (prototype EpochWatermarkEvictionPolicy.)) entries now-ms)
  (let ((victim-k #f)
        (victim-e #f)
        (min-ep   0)
        (oldest   +cache-u64-max+))
    (hash-for-each
      (lambda (k e)
        (when (cache-entry-evictable-fast? p e now-ms)
          (let ((ep (cache-entry-epoch e))
                (la (cache-entry-last-hit-ms e)))
            (when (or (not victim-e)
                      (fx< ep min-ep)
                      (and (fx= ep min-ep) (< la oldest)))
              (set! min-ep ep)
              (set! oldest la)
              (set! victim-k k)
              (set! victim-e e)))))
      entries)
    (and victim-e (cons victim-k victim-e))))

;; Causal-cone reactive invalidation check: integrates with `ReactiveConfigLensMixin.`.
(defmethod/tracked (cache-causal-cone-invalidates? (p (prototype CachePolicyBase.)) dirty-keys)
  (and (pair? dirty-keys)
       (or (memq 'weights-epoch dirty-keys)
           (memq 'config-epoch dirty-keys)
           (memq 'producer-key dirty-keys)
           (memq 'kv-layout dirty-keys))
       #t))
