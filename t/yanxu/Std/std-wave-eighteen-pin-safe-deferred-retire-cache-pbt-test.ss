;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-Eighteen (Ceiling XXXVI) Verification Suite:
;;; Pin-Safe Deferred-Retirement Causal-Epoch `Std.Cache`, Unlocked Re-Entrancy-Safe
;;; Teardown, Atomic `lookup-and-pin!`/`find-and-pin!`, Actor-Fanout Concurrency Stress,
;;; `Std.Testing` PBT/Complexity/Bench & Zero-`Any` Cartridge Closure
;;; (`t/yanxu/Std/std-wave-eighteen-pin-safe-deferred-retire-cache-pbt-test.ss`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate element?)
        :tao3k/kontinuum/std/cache/types
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/cache/interface
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache)

(export std-wave-eighteen-pin-safe-deferred-retire-cache-pbt-test)

;; Declarative `Std.Testing` PBT, complexity & benchmark specification.
(define-algorithm-spec PinSafeDeferredRetireCacheSpec. [AlgorithmVerificationSpec.]
  (engine: BoundedCacheStoreBase.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (properties
    (property "three-way-conservation-and-zero-pinned-uaf" (spec)
      (trials: 120)
      (seed: 20261218)
      ((cap   (gen-fixnum-range 2 8))
       (ops   (gen-fixnum-range 10 36))
       (fence (gen-fixnum-range 1 5)))
      (let* ((retained 0)
             (released 0)
             (pin-uaf  0)
             (pinned-handles '())
             (st (make-bounded-cache-store
                   cap
                   policy: PinProtectedLruPolicy.
                   auto-evict?: #t
                   on-evict!: (lambda (_k e)
                                (when (fx> (cache-entry-pins e) 0)
                                  (set! pin-uaf (fx+ pin-uaf 1)))
                                (set! released (fx+ released 1))))))
        (let lp ((i 0))
          (when (fx< i ops)
            (let* ((k  (fxmodulo (fx* i 5) (fx* cap 2)))
                   (ep (fx+ (cache-store-epoch-fence st) (fxmodulo i 4))))
              (cache-store-insert!
                st k "pbt" i (fx* i 10) 0 ep
                on-admit: (lambda () (set! retained (fx+ retained 1)) #t))
              (when (fx= (fxmodulo i 3) 0)
                (let ((ce (cache-store-lookup-and-pin! st k (fx* i 10))))
                  (when ce
                    (set! pinned-handles (cons ce pinned-handles)))))
              (when (fx= (fxmodulo i 7) 4)
                (cache-store-invalidate-epoch! st (fx+ (cache-store-epoch-fence st) 1))))
            (lp (fx+ i 1))))
        (let* ((live-mid (cache-store-live-count st))
               (ret-mid  (cache-store-retired-count st))
               (cons-mid? (and (fx<= live-mid cap)
                               (fx= pin-uaf 0)
                               (fx= retained (fx+ released live-mid ret-mid)))))
          (cache-store-invalidate-epoch! st (fx+ (cache-store-epoch-fence st) fence))
          (cache-store-close! st)
          (let ((live-post (cache-store-live-count st))
                (ret-post  (cache-store-retired-count st)))
            (for-each (lambda (ce) (cache-store-unpin-entry! st ce)) pinned-handles)
            (and cons-mid?
                 (fx= live-post 0)
                 (fx= pin-uaf 0)
                 (fx= (cache-store-retired-count st) 0)
                 (fx= retained released)
                 (fx>= ret-post 0))))))

    (property "stale-epoch-admission-fail-closed-after-fence" (spec)
      (trials: 120)
      (seed: 20261219)
      ((fence  (gen-fixnum-range 2 20))
       (offset (gen-fixnum-range 1 5)))
      (let* ((st (make-bounded-cache-store 8 policy: EpochWatermarkEvictionPolicy. auto-evict?: #t))
             (stale-ep (fxmax 0 (fx- fence offset))))
        (cache-store-invalidate-epoch! st fence)
        (let ((admit-stale?   (cache-store-insert! st 'stale "s" 1 100 0 stale-ep))
              (admit-default? (cache-store-insert! st 'auto  "s" 2 100))
              (admit-fresh?   (cache-store-insert! st 'fresh "s" 3 100 0 (fx+ fence offset))))
          (and (eq? admit-stale? #f)
               (eq? admit-default? #t)
               (eq? admit-fresh? #t)
               (fx= (cache-store-epoch-fence st) fence)
               (eq? (cache-store-lookup! st 'stale 110) #f)
               (fx= (cache-store-lookup! st 'auto  110) 2)
               (fx= (cache-store-lookup! st 'fresh 110) 3)))))

    (property "multi-generation-pinned-overwrite-and-close-drain" (spec)
      (trials: 120)
      (seed: 20261220)
      ((gens (gen-fixnum-range 2 7)))
      (let* ((retained 0)
             (released 0)
             (pin-uaf  0)
             (handles  '())
             (st (make-bounded-cache-store
                   4
                   policy: LruEvictionPolicy.
                   auto-evict?: #t
                   on-evict!: (lambda (_k e)
                                (when (fx> (cache-entry-pins e) 0)
                                  (set! pin-uaf (fx+ pin-uaf 1)))
                                (set! released (fx+ released 1))))))
        (let lp ((g 0))
          (when (fx< g gens)
            (cache-store-insert!
              st 'hot-key "g" g (fx* g 10) 0 g
              on-admit: (lambda () (set! retained (fx+ retained 1)) #t))
            (let ((ce (cache-store-lookup-and-pin! st 'hot-key (fx* g 10))))
              (when ce (set! handles (cons ce handles))))
            (lp (fx+ g 1))))
        (let ((live-before (cache-store-live-count st))
              (ret-before  (cache-store-retired-count st)))
          (cache-store-close! st)
          (let ((rel-before-unpin released))
            (for-each (lambda (ce) (cache-store-unpin-entry! st ce)) handles)
            (and (fx= live-before 1)
                 (fx= ret-before (fx- gens 1))
                 (fx= rel-before-unpin 0)
                 (fx= pin-uaf 0)
                 (fx= (cache-store-live-count st) 0)
                 (fx= (cache-store-retired-count st) 0)
                 (fx= retained gens)
                 (fx= released gens)))))))

  (complexity
    (complexity-law "cache-lookup-and-pin-unpin-const-time" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (setup: (n)
        (let ((st (make-bounded-cache-store n policy: PinProtectedLruPolicy. auto-evict?: #t)))
          (let lp ((i 0))
            (when (fx< i n)
              (cache-store-insert! st i "bench" i i 0 1)
              (lp (fx+ i 1))))
          (cons st (fxquotient n 2))))
      (op: (pair _n)
        (let ((ce (cache-store-lookup-and-pin! (car pair) (cdr pair) 99999)))
          (when ce (cache-store-unpin-entry! (car pair) ce))
          ce))))

  (benchmarks
    (benchmark "cache-lookup-and-pin-unpin-hot" (spec)
      (iters: 3000)
      (warmup: 300)
      (samples: 5)
      (max-us-per-op: 15.0)
      (setup: ()
        (let ((st (make-bounded-cache-store 16 policy: PinProtectedLruPolicy. auto-evict?: #t)))
          (cache-store-insert! st 42 "hot" 1337 100 0 1)
          st))
      (op: (st)
        (let ((ce (cache-store-lookup-and-pin! st 42 200)))
          (let ((v (cache-entry-payload ce)))
            (cache-store-unpin-entry! st ce)
            v))))))

(def std-wave-eighteen-pin-safe-deferred-retire-cache-pbt-test
  (test-suite "Wave-18 Ceiling XXXVI: Pin-Safe Deferred-Retire Std.Cache, Unlocked Teardown & Zero-Any Closure"
    (test-case "M35a: invalidate-epoch!, invalidate-scope!, remove!, sweep-expired! & close! defer pinned release"
      (let* ((released-keys '())
             (pin-uaf 0)
             (st (make-bounded-cache-store
                   4
                   policy: PinProtectedLruPolicy.
                   auto-evict?: #t
                   on-evict!: (lambda (k e)
                                (when (fx> (cache-entry-pins e) 0)
                                  (set! pin-uaf (fx+ pin-uaf 1)))
                                (set! released-keys (cons k released-keys))))))
        ;; 1. Pinned entry survives `invalidate-epoch!` as a retired tombstone until unpin.
        (check (cache-store-insert! st 'k1 "a" 101 100 0 1) => #t)
        (check (cache-store-insert! st 'k2 "a" 202 100 0 1) => #t)
        (let ((ce1 (cache-store-lookup-and-pin! st 'k1 110)))
          (check (cache-entry? ce1) => #t)
          (check (cache-store-invalidate-epoch! st 2) => 2)
          (check (cache-store-live-count st) => 0)
          (check (cache-store-retired-count st) => 1)
          (check (cache-store-lookup! st 'k1 120) => #f)
          ;; Only unpinned 'k2 was released immediately; pinned 'k1 MUST NOT be released yet!
          (check released-keys => '(k2))
          (check (cache-store-unpin-entry! st ce1) => #t)
          (check (cache-store-retired-count st) => 0)
          (check released-keys => '(k1 k2)))
        ;; 2. Non-forced `sweep-expired!` skips pinned expired entry; releases once unpinned.
        (set! released-keys '())
        (check (cache-store-insert! st 'k3 "b" 303 100 150 2) => #t)
        (let ((ce3 (cache-store-lookup-and-pin! st 'k3 110)))
          (check (cache-store-sweep-expired! st 200 #f) => 0)
          (check (cache-store-live-count st) => 1)
          (check released-keys => '())
          (check (cache-store-unpin-entry! st ce3) => #t)
          (check (cache-store-sweep-expired! st 200 #f) => 1)
          (check released-keys => '(k3)))
        ;; 3. `remove!` & `invalidate-scope!` defer pinned entries cleanly.
        (set! released-keys '())
        (check (cache-store-insert! st 'k4 "s1" 404 200 0 2) => #t)
        (check (cache-store-pin! st 'k4) => #t)
        (check (cache-store-invalidate-scope! st "s1") => 1)
        (check (cache-store-live-count st) => 0)
        (check (cache-store-retired-count st) => 1)
        (check released-keys => '())
        (check (cache-store-unpin! st 'k4) => #t)
        (check (cache-store-retired-count st) => 0)
        (check released-keys => '(k4))
        (check pin-uaf => 0)))

    (test-case "M35c: Unlocked on-evict! allows re-entrant store queries & mutations without deadlock"
      (let* ((reentrant-live-seen -1)
             (reentrant-stats-len 0)
             (reentrant-lookup-ok? #f)
             (st #f))
        (set! st
          (make-bounded-cache-store
            2
            policy: LruEvictionPolicy.
            auto-evict?: #t
            on-evict!: (lambda (_k _e)
                         ;; Re-entrantly query stats AND acquire `mu` via `lookup!` inside `on-evict!`!
                         (set! reentrant-live-seen (cache-store-live-count st))
                         (set! reentrant-stats-len (length (cache-store-stats-alist st)))
                         (cache-store-lookup! st 'nonexistent 999)
                         (set! reentrant-lookup-ok? #t))))
        (check (cache-store-insert! st 'a "x" 1 10 0 0) => #t)
        (check (cache-store-remove! st 'a) => #t)
        (check reentrant-live-seen => 0)
        (check (> reentrant-stats-len 5) => #t)
        (check reentrant-lookup-ok? => #t)))

    (test-case "M35d: Atomic find-and-pin!, with-pinned-entry! exception safety & radix arena zero-leak"
      (let* ((st (make-bounded-cache-store 4 policy: TtlFirstLruEvictionPolicy. auto-evict?: #t)))
        (check (cache-store-insert! st "p3" "sc" 3 10 0 1) => #t)
        (check (cache-store-insert! st "p7" "sc" 7 10 0 1) => #t)
        (check (cache-store-insert! st "p5" "sc" 5 10 0 1) => #t)
        (let ((best (cache-store-find-and-pin!
                      st
                      (lambda (_k e) (cache-entry-payload e))
                      20)))
          (check (cache-entry? best) => #t)
          (check (cache-entry-payload best) => 7)
          (check (cache-entry-pins best) => 1)
          ;; Exception inside `with-pinned-entry!` MUST still deterministically unpin.
          (check
            (with-catch
              (lambda (_ex) 'caught)
              (lambda ()
                (cache-store-with-pinned-entry! st best (lambda (_e) (error "boom")))))
            => 'caught)
          (check (cache-entry-pins best) => 0)))
      ;; Radix arena zero-leak when entry is pinned across `invalidate-epoch!`
      (let* ((arena (emmu-arena-create 8 4096))
             (b0    (emmu-slab-alloc! arena))
             (rc    (radix-create arena 2))
             (st    (radix-cache-store rc)))
        (check (radix-insert! rc 5001 b0 100) => 1)
        (emmu-slab-release! arena b0)
        (check (emmu-arena-live-blocks arena) => 1)
        (let ((ce (cache-store-lookup-and-pin! st 5001 110)))
          (check (cache-entry? ce) => #t)
          (cache-store-invalidate-epoch! st 1)
          ;; Arena block MUST remain alive while pinned!
          (check (emmu-arena-live-blocks arena) => 1)
          (check (cache-store-unpin-entry! st ce) => #t)
          ;; Released deterministically on final unpin!
          (check (emmu-arena-live-blocks arena) => 0))
        (radix-destroy! rc)
        (emmu-arena-destroy! arena)))

    (test-case "M35e & M35f: Generation-checked policy cache & Zero-Any sealed StdCache + Cartridge contracts"
      (validate StdCacheScopeType (.@ Cache core exports))
      (check (element? ProofCarryingSkillCartridgeEngineContract ProofCarryingSkillCartridgeEngine.) => #t)
      (let* ((st (make-bounded-cache-store 2 policy: PinProtectedLruPolicy. auto-evict?: #t))
             (gc (cache-policy-evictable-gen-cache)))
        (cache-store-insert! st 'x "s" 1 10 0 1)
        (cache-store-insert! st 'y "s" 2 20 0 1)
        (cache-store-insert! st 'z "s" 3 30 0 1)
        (check (> (clos-gen-cache-hits gc) 0) => #t)
        ;; Deep-hunt check: overwrite existing key with higher epoch advances current-epoch (L429)
        (check (cache-store-insert! st 'y "s" 22 40 0 5) => #t)
        (check (cache-store-current-epoch st) => 5)))

    (test-case "Actor-Fanout multi-Actor concurrent lookup-and-pin! vs invalidate/overwrite/reset-stats!"
      (let* ((retained-b (make-atomic-fxbox 0))
             (released-b (make-atomic-fxbox 0))
             (uaf-b      (make-atomic-fxbox 0))
             (dbl-b      (make-atomic-fxbox 0))
             (hits-b     (make-atomic-fxbox 0))
             (stop-b     (make-atomic-fxbox 0))
             (st (make-bounded-cache-store
                   8
                   policy: PinProtectedLruPolicy.
                   auto-evict?: #t
                   on-evict!: (lambda (_k e)
                                (when (fx> (cache-entry-pins e) 0)
                                  (atomic-fxbox-fetch-add! uaf-b 1 (memory-order relaxed)))
                                (let ((pl (cache-entry-payload e)))
                                  ;; Payload is an atomic-fxbox (0 = live, 1 = released).
                                  (let ((prev (atomic-fxbox-swap! pl 1 (memory-order acquire-release))))
                                    (when (not (fx= prev 0))
                                      (atomic-fxbox-fetch-add! dbl-b 1 (memory-order relaxed)))))
                                (atomic-fxbox-fetch-add! released-b 1 (memory-order relaxed))))))
        ;; Seed initial keys
        (let lp ((k 0))
          (when (fx< k 8)
            (let ((pl (make-atomic-fxbox 0)))
              (cache-store-insert!
                st k "fanout" pl 10 0 0
                on-admit: (lambda () (atomic-fxbox-fetch-add! retained-b 1 (memory-order relaxed)) #t)))
            (lp (fx+ k 1))))
        ;; 4 concurrent reader Actors: atomic lookup-and-pin -> verify payload unreleased -> unpin-entry
        (let ((readers
                (let mk ((tid 0) (acc '()))
                  (if (fx>= tid 4)
                    acc
                    (let ((th (spawn
                                (lambda ()
                                  (let rlp ((i 0))
                                    (when (fx= (atomic-fxbox-ref stop-b (memory-order acquire)) 0)
                                      (let* ((k  (fxmodulo (fx+ i tid) 8))
                                             (ce (cache-store-lookup-and-pin! st k (fx+ 100 i))))
                                        (when ce
                                          (let ((pl (cache-entry-payload ce)))
                                            (when (not (fx= (atomic-fxbox-ref pl (memory-order acquire)) 0))
                                              (atomic-fxbox-fetch-add! uaf-b 1 (memory-order relaxed))))
                                          (atomic-fxbox-fetch-add! hits-b 1 (memory-order relaxed))
                                          (cache-store-unpin-entry! st ce)))
                                      (when (fx< i 800)
                                        (rlp (fx+ i 1)))))))))
                      (mk (fx+ tid 1) (cons th acc)))))))
          ;; Concurrent writer: overwrites, epoch fences, sweeps & serialized stat resets
          (let wlp ((w 0))
            (when (fx< w 200)
              (let ((k  (fxmodulo w 8))
                    (ep (cache-store-epoch-fence st))
                    (pl (make-atomic-fxbox 0)))
                (cache-store-insert!
                  st k "fanout" pl (fx+ 1000 w) 0 ep
                  on-admit: (lambda () (atomic-fxbox-fetch-add! retained-b 1 (memory-order relaxed)) #t))
                (when (fx= (fxmodulo w 15) 0)
                  (cache-store-invalidate-epoch! st (fx+ ep 1)))
                (when (fx= (fxmodulo w 20) 0)
                  (cache-store-sweep-expired! st (fx+ 1000 w) #f))
                (when (fx= (fxmodulo w 25) 0)
                  (cache-store-reset-stats! st)))
              (wlp (fx+ w 1))))
          (atomic-fxbox-set! stop-b 1 (memory-order release))
          (for-each thread-join! readers)
          (cache-store-close! st)
          (check (atomic-fxbox-ref uaf-b (memory-order acquire)) => 0)
          (check (atomic-fxbox-ref dbl-b (memory-order acquire)) => 0)
          (check (> (atomic-fxbox-ref hits-b (memory-order acquire)) 0) => #t)
          (check (cache-store-live-count st) => 0)
          (check (cache-store-retired-count st) => 0)
          (check (atomic-fxbox-ref retained-b (memory-order acquire))
                 => (atomic-fxbox-ref released-b (memory-order acquire))))))

    (test-case "Idle-TTL sweep, CLOS-MOP pin-evictability guard, and EpochWatermark smallest-epoch victim selection"
      ;; 1. `cache-store-sweep-expired!` with `idle-ttl-ms:` evicts only once idle >= ttl
      (let ((st-idle (make-bounded-cache-store 4 policy: PinProtectedLruPolicy.)))
        (cache-store-insert! st-idle 'k-idle "s" 'v 1000 0 0)
        (check (cache-store-sweep-expired! st-idle 1050 #f idle-ttl-ms: 100) => 0)
        (check (cache-store-sweep-expired! st-idle 1150 #f idle-ttl-ms: 100) => 1)
        (check (cache-store-live-count st-idle) => 0)
        (cache-store-close! st-idle))
      ;; 2. Tracked CLOS-MOP `cache-entry-evictable?` on `CachePolicyBase.` rejects pinned entries
      (let ((st-mop (make-bounded-cache-store 4 policy: CachePolicyBase.)))
        (cache-store-insert! st-mop 'k-pin "s" 'v 10 0 0)
        (let ((ce (cache-store-lookup-and-pin! st-mop 'k-pin 11)))
          (check (cache-entry-evictable? CachePolicyBase. ce 20) => #f)
          (cache-store-unpin-entry! st-mop ce)
          (check (cache-entry-evictable? CachePolicyBase. ce 20) => #t))
        (cache-store-close! st-mop))
      ;; 3. `EpochWatermarkEvictionPolicy.` evicts strictly smallest epoch first
      (let ((st-ep (make-bounded-cache-store 2 policy: EpochWatermarkEvictionPolicy. auto-evict?: #t)))
        (cache-store-insert! st-ep 'ep-hi "s" 'v-hi 10 0 5)
        (cache-store-insert! st-ep 'ep-lo "s" 'v-lo 20 0 2)
        (cache-store-insert! st-ep 'ep-new "s" 'v-new 30 0 6)
        (check (cache-store-lookup! st-ep 'ep-lo 31) => #f)
        (check (cache-store-lookup! st-ep 'ep-hi 31) => 'v-hi)
        (check (cache-store-lookup! st-ep 'ep-new 31) => 'v-new)
        (cache-store-close! st-ep))
      ;; 4. `PinProtectedLruPolicy.` fast-path unexpired TTL guard + `cache-store-evict-one!` boolean result
      ;;    + `cache-store-insert!` with `update-payload?: #f` epoch bump
      (let ((st-ttl (make-bounded-cache-store 4 policy: PinProtectedLruPolicy. auto-evict?: #f)))
        (cache-store-insert! st-ttl 'k-ttl "s" 'v1 100 500 1)
        ;; Refresh existing entry without replacing payload, advancing epoch 1 -> 5
        (check (cache-store-insert! st-ttl 'k-ttl "s" 'v2 110 500 5 update-payload?: #f) => #t)
        (let ((ce (cache-store-lookup-and-pin! st-ttl 'k-ttl 120)))
          (check (cache-entry-payload ce) => 'v1)
          (check (cache-entry-epoch ce) => 5)
          (cache-store-unpin-entry! st-ttl ce))
        ;; Before TTL expiry (now=200 < 500), PinProtectedLruPolicy. fast-path MUST NOT evict!
        (check (cache-store-evict-one! st-ttl 200) => #f)
        (check (cache-store-live-count st-ttl) => 1)
        ;; After TTL expiry (now=600 >= 500), `cache-store-evict-one!` MUST evict and return #t!
        (check (cache-store-evict-one! st-ttl 600) => #t)
        (check (cache-store-live-count st-ttl) => 0)
        (check (cache-store-evict-one! st-ttl 600) => #f)
        (cache-store-close! st-ttl))
      ;; 5. `TtlFirstLruEvictionPolicy.` evicts TTL-expired entry (`now-ms >= tex`) ahead of older live LRU
      ;;    and advances `current-epoch` monotonically on the evict-then-insert path
      (let ((st-tlru (make-bounded-cache-store 2 policy: TtlFirstLruEvictionPolicy. auto-evict?: #t)))
        (cache-store-insert! st-tlru 'k-live "s" 'v-live 10 0 1)
        (cache-store-insert! st-tlru 'k-exp "s" 'v-exp 20 100 1)
        (cache-store-insert! st-tlru 'k-new "s" 'v-new 100 0 7)
        (check (cache-store-lookup! st-tlru 'k-exp 100) => #f)
        (check (cache-store-lookup! st-tlru 'k-live 100) => 'v-live)
        (check (cache-store-lookup! st-tlru 'k-new 100) => 'v-new)
        (check (cache-store-current-epoch st-tlru) => 7)
        (cache-store-insert! st-tlru 'k-older-ep "s" 'v-old 110 0 3)
        (check (cache-store-current-epoch st-tlru) => 7)
        (cache-store-close! st-tlru)))

    (verify-spec-in-test-suite! PinSafeDeferredRetireCacheSpec.)))
