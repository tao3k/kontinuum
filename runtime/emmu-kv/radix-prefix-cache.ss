;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Pure-Scheme O(1) Radix Prefix-Cache with Continuum Tool-Aware TTL
;;; Pinning, Arena/Bitset Microbench Loops & `Std.Cache` Backing Store
;;; (`runtime/emmu-kv/radix-prefix-cache.ss`).
;;;
;;; Architectural Properties:
;;;   - ZERO `csrc/ffi` imports.
;;;   - Backed directly by `Std.Cache` (`bounded-cache-store` with
;;;     `PinProtectedLruPolicy.` and deterministic `on-evict!` arena slab
;;;     release) for zero-leak refcount conservation and 128B `still`-slab
;;;     cache telemetry (`radix-cache-stats`, `radix-cache-telemetry-collector`).

(import :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/runtime/emmu-kv/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/vocab-bitset)

(export
  radix-cache
  radix-cache?
  radix-cache-store
  radix-cache-destroyed?
  radix-cache-stats
  radix-cache-telemetry-collector
  radix-create
  radix-destroy!
  radix-insert!
  radix-lookup
  radix-pin-ttl!
  radix-release!
  radix-evict-lru!
  radix-live-entries
  ;; EMMU-KV Session Prefix-Cache Feature (`Std.Cache` `PinProtectedLruPolicy.` + GDN Pool)
  (struct-out emmu-radix-anchor)
  (struct-out emmu-radix-session-cache)
  emmu-radix-session-for-runtime
  emmu-radix-session-reset!
  emmu-radix-session-rebase!
  emmu-radix-pin-star-root!
  emmu-radix-lcp-len
  emmu-radix-session-continue!
  emmu-radix-session-stats
  arena-bench-cow-ops
  bitset-bench-152k)

(def +u64-max+ +cache-u64-max+)

(def (%valid-u64? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +u64-max+)))

(defstruct radix-cache
  ((arena :- :t)
   (store :- bounded-cache-store))
  final: #t)

(def (radix-create arena (capacity : :fixnum))
  (if (or (not arena) (fx<= capacity 0))
    #f
    (let ((st (make-bounded-cache-store
                capacity
                policy: PinProtectedLruPolicy.
                name: 'kont-radix-cache
                auto-evict?: #f
                on-evict!: (lambda (_k e)
                             (emmu-slab-release! arena (cache-entry-payload e))))))
      (make-radix-cache arena st))))

(def (radix-cache-destroyed? r) => :boolean
  (if (not (radix-cache? r))
    #t
    (cache-store-closed? (radix-cache-store r))))

(def (radix-cache-stats r) => :list
  (if (not (radix-cache? r))
    '()
    (cache-store-stats-alist (radix-cache-store r))))

(def (radix-cache-telemetry-collector r (prefix : :string := "radix_prefix_cache"))
  (if (not (radix-cache? r))
    #f
    (make-cache-telemetry-collector (radix-cache-store r) prefix)))

(def (radix-destroy! r) => :void
  (when (radix-cache? r)
    (cache-store-close! (radix-cache-store r)))
  (void))

(def (radix-insert! r prefix-hash (block-id : :fixnum) now-ms)
  (if (or (not (radix-cache? r))
          (fx< block-id 0)
          (not (%valid-u64? prefix-hash))
          (not (%valid-u64? now-ms)))
    0
    (let ((arena (radix-cache-arena r))
          (store (radix-cache-store r)))
      (if (cache-store-insert!
            store prefix-hash "radix" block-id now-ms 0 0
            auto-evict?: #f
            update-payload?: #f
            on-admit: (lambda ()
                        (fx>= (emmu-slab-retain! arena block-id) 0)))
        1
        0))))

(def (radix-lookup r prefix-hash now-ms)
  (if (or (not (radix-cache? r))
          (not (%valid-u64? prefix-hash))
          (not (%valid-u64? now-ms)))
    -1
    (let ((hit (cache-store-lookup! (radix-cache-store r) prefix-hash now-ms)))
      (if (fixnum? hit) hit -1))))

(def (radix-pin-ttl! r prefix-hash now-ms ttl-ms)
  (if (or (not (radix-cache? r))
          (not (%valid-u64? prefix-hash))
          (not (%valid-u64? now-ms))
          (not (%valid-u64? ttl-ms)))
    0
    (if (cache-store-pin-ttl! (radix-cache-store r) prefix-hash now-ms ttl-ms)
      1
      0)))

(def (radix-release! r prefix-hash)
  (if (or (not (radix-cache? r))
          (not (%valid-u64? prefix-hash)))
    0
    (if (cache-store-remove! (radix-cache-store r) prefix-hash)
      1
      0)))

(def (radix-evict-lru! r now-ms (max-evict : :fixnum))
  (if (or (not (radix-cache? r))
          (fx<= max-evict 0)
          (not (%valid-u64? now-ms)))
    0
    (cache-store-evict-lru! (radix-cache-store r) now-ms max-evict)))

(def (radix-live-entries r)
  (if (not (radix-cache? r))
    0
    (cache-store-live-count (radix-cache-store r))))

;; Direct Scheme microbench loops over the native slab-arena & bitset primitives.
(def (arena-bench-cow-ops (ops : :fixnum))
  (if (fx<= ops 0)
    0
    (let ((a (emmu-arena-create 256 4096)))
      (if (not a)
        0
        (let ((root (emmu-slab-alloc! a)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i ops)
              (begin
                (emmu-slab-release! a root)
                (let ((live (emmu-arena-live-blocks a)))
                  (emmu-arena-destroy! a)
                  (if (fx= live 0) acc 0)))
              (let* ((r1 (emmu-slab-retain! a root))
                     (r2 (emmu-slab-release! a root)))
                (lp (fx+ i 1) (+ acc r1 r2))))))))))

(def (bitset-bench-152k (iters : :fixnum))
  (if (fx<= iters 0)
    0
    (let* ((v 151936)
           (ci-cache (vocab-bitset-create v))
           (cd-mask  (vocab-bitset-create v))
           (merged   (vocab-bitset-create v))
           (logits   (make-f32vector v 0.0)))
      (if (or (not ci-cache) (not cd-mask) (not merged))
        (begin
          (when ci-cache (vocab-bitset-destroy! ci-cache))
          (when cd-mask  (vocab-bitset-destroy! cd-mask))
          (when merged   (vocab-bitset-destroy! merged))
          0)
        (begin
          (let init ((i 0))
            (when (fx< i v)
              (f32vector-set! logits i (flsin (fl* (exact->inexact (fx+ i 1)) 0.013)))
              (when (fx= (fxmodulo i 73) 0) (vocab-bitset-allow! ci-cache i))
              (when (not (fx= (fxmodulo i 3) 0)) (vocab-bitset-allow! cd-mask i))
              (init (fx+ i 1))))
          (let lp ((it 0) (acc 0))
            (if (fx>= it iters)
              (begin
                (vocab-bitset-destroy! ci-cache)
                (vocab-bitset-destroy! cd-mask)
                (vocab-bitset-destroy! merged)
                acc)
              (begin
                (vocab-bitset-intersect! merged ci-cache cd-mask)
                (let ((tok (vocab-bitset-apply-and-argmax-f32 merged logits v)))
                  (lp (fx+ it 1) (+ acc (if (fx>= tok 0) tok 0))))))))))))

;; ============================================================================
;; EMMU-KV Session Prefix-Cache Feature (`Std.Cache` + Hybrid GDN+GQA Pool)
;; ============================================================================
;; Fits natively inside `runtime/emmu-kv/radix-prefix-cache.ss` using the EXACT
;; same `Std.Cache` (`bounded-cache-store` + `PinProtectedLruPolicy.`) substrate
;; and deterministic `on-evict!` GDN-slot release (`0` leaks, `Lean 4 Thm 14`
;; hybrid Full-Attention `sess[12]` prefix coherency).

(defstruct emmu-radix-anchor
  ((slot-id     : :fixnum)
   (prefix-toks : :list)
   (prefix-len  : :fixnum))
  final: #t)

(defstruct emmu-radix-session-cache
  ((store          : bounded-cache-store)
   (anchors        : :t)       ;; hash-table-eqv: prefix-hash -> `emmu-radix-anchor`
   (gdn-pool       : :t)       ;; bound `gdn-lineage-pool` (for deterministic `on-evict!` release)
   (star-root-hash : :t)       ;; pinned `Slot_0` hash (protected from LRU & rebase!)
   (hits           : :fixnum)
   (misses         : :fixnum)
   (rebases        : :fixnum)
   (saved-toks     : :fixnum))
  final: #t)

(def %erx-mu (make-mutex 'kont-emmu-radix-sessions))
(def %erx-table (make-hash-table-eq))

(def (emmu-radix-lcp-len a b) => :fixnum
  (let lp ((x a) (y b) (k 0))
    (if (and (pair? x) (pair? y) (fx= (car x) (car y)))
      (lp (cdr x) (cdr y) (fx+ k 1))
      k)))

(def (%erx-toks-prefix? pfx full) => :boolean
  (let lp ((a pfx) (b full))
    (cond ((null? a) #t) ((null? b) #f) ((fx= (car a) (car b)) (lp (cdr a) (cdr b))) (else #f))))

(def (%erx-take xs k)
  (let lp ((r xs) (i k) (acc '()))
    (if (or (fx<= i 0) (null? r)) (reverse acc) (lp (cdr r) (fx- i 1) (cons (car r) acc)))))

(def (%erx-drop xs k)
  (let lp ((r xs) (i k))
    (if (or (fx<= i 0) (null? r)) r (lp (cdr r) (fx- i 1)))))

(def (%erx-hash-toks toks) => :fixnum
  (let ((mask #x0FFFFFFFFFFFFFFF))
    (let lp ((xs toks) (h 146959810393466560))
      (if (null? xs)
        h
        (lp (cdr xs) (fxand (fxwrap* (fxxor h (car xs)) 1099511627) mask))))))

(def (%make-emmu-radix-session-cache (capacity : :fixnum) pool)
  (let ((anc-ht (make-hash-table-eqv)))
    (let ((st (make-bounded-cache-store
                (fxmax 2 capacity)
                policy: PinProtectedLruPolicy.
                name: 'kont-emmu-radix-session
                auto-evict?: #t
                on-evict!: (lambda (k e)
                             (hash-remove! anc-ht k)
                             (let ((sid (cache-entry-payload e)))
                               (when (and pool (fixnum? sid) (fx>= sid 0))
                                 (with-catch void (lambda () (gdn-pool-release-slot! pool sid)))))))))
      (emmu-radix-session-cache st anc-ht pool #f 0 0 0 0))))

(def (emmu-radix-session-for-runtime rt sess (capacity : :fixnum := 3))
  (mutex-lock! %erx-mu)
  (unwind-protect
    (let ((c (hash-get %erx-table rt)))
      (if (emmu-radix-session-cache? c)
        c
        (let ((nc (%make-emmu-radix-session-cache capacity (and sess (model-session-gdn-pool sess)))))
          (hash-put! %erx-table rt nc)
          nc)))
    (mutex-unlock! %erx-mu)))

(def (emmu-radix-session-reset! rt)
  (mutex-lock! %erx-mu)
  (unwind-protect
    (let ((c (hash-get %erx-table rt)))
      (when (emmu-radix-session-cache? c)
        (cache-store-close! (emmu-radix-session-cache-store c))
        (hash-clear! (emmu-radix-session-cache-anchors c)))
      (hash-remove! %erx-table rt))
    (mutex-unlock! %erx-mu)))

;; `Supersede-Mass` Rebase: flushes all unpinned trajectory anchors from `Std.Cache`
;; (releasing their GDN pool slots via `on-evict!` while preserving any pinned Star-Root!),
;; scrubbing superseded facts out of GDN's recurrent state matrix `S_t`.
(def (emmu-radix-session-rebase! rt)
  (let ((c (begin (mutex-lock! %erx-mu)
                  (unwind-protect (hash-get %erx-table rt) (mutex-unlock! %erx-mu)))))
    (when (emmu-radix-session-cache? c)
      (using (rc c :- emmu-radix-session-cache)
        (let ((star-k rc.star-root-hash)
              (to-drop '()))
          (hash-for-each
            (lambda (k _a)
              (unless (and star-k (eqv? k star-k))
                (set! to-drop (cons k to-drop))))
            rc.anchors)
          (for-each
            (lambda (k)
              (cache-store-remove! rc.store k)
              (hash-remove! rc.anchors k))
            to-drop)
          (set! rc.rebases (fx+ rc.rebases 1)))))))

;; Pin a static Star-Root anchor (`EmmuStarRootDecisionPolicy.`) with long TTL via `PinProtectedLruPolicy.`!
(def (emmu-radix-pin-star-root! rt sess (root-toks : :list))
  (let* ((rc (emmu-radix-session-for-runtime rt sess 4))
         (pool (model-session-gdn-pool sess))
         (rlen (length root-toks))
         (rhash (%erx-hash-toks root-toks))
         (now-ms (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
    (using (c rc :- emmu-radix-session-cache)
      (if (or (not pool) (fx<= rlen 4))
        #f
        (or (and (hash-get c.anchors rhash)
                 (begin (set! c.star-root-hash rhash) #t))
            (begin
              (model-session-reset! sess)
              (model-session-forward-hidden! sess root-toks)
              (let ((sid (gdn-pool-alloc-and-snapshot-async! pool -1 1 (list-ref root-toks (fx- rlen 1)))))
                (gdn-pool-drain-tickets! pool)
                (when (fx>= sid 0)
                  (when (cache-store-insert! c.store rhash "emmu-star-root" sid now-ms 0 0
                                             auto-evict?: #t update-payload?: #f)
                    (cache-store-pin-ttl! c.store rhash now-ms 86400000) ;; pinned 24h via `PinProtectedLruPolicy.`!
                    (hash-put! c.anchors rhash (emmu-radix-anchor sid root-toks rlen))
                    (set! c.star-root-hash rhash)))
                (fx>= sid 0))))))))

(def (emmu-radix-session-stats (c : emmu-radix-session-cache))
  (using (rc c :- emmu-radix-session-cache)
    (append (cache-store-stats-alist rc.store)
            (list (cons 'emmu-hits rc.hits)
                  (cons 'emmu-misses rc.misses)
                  (cons 'emmu-rebases rc.rebases)
                  (cons 'emmu-saved-tokens rc.saved-toks)))))

;; Continue token stream `pids` through Kontinuum's EMMU-KV `Std.Cache` + `gdn-lineage-pool`.
;; When `force-rebase?` is `#t` (`Supersede-Mass >= 2`), flushes stale unpinned GDN anchors
;; first to scrub superseded facts from `S_t` before re-anchoring cleanly!
;; Returns `(values total-prompt-toks saved-toks resumed?)`.
(def (emmu-radix-session-continue! rt sess (pids : :list) (anc-len-req : :fixnum := -1)
                                   (force-rebase? : :boolean := #f))
  (when force-rebase?
    (emmu-radix-session-rebase! rt))
  (let* ((rc   (emmu-radix-session-for-runtime rt sess 4))
         (pool (model-session-gdn-pool sess))
         (n    (length pids))
         (anc-len (if (and (fx> anc-len-req 8) (fx< anc-len-req n)) anc-len-req (fxmax 0 (fx- n 1))))
         (now-ms (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
    (using (c rc :- emmu-radix-session-cache)
      (if (or (not pool) (fx<= anc-len 8) (fx<= n 1))
        (begin
          (model-session-reset! sess)
          (when (fx> n 1) (model-session-forward-hidden! sess (%erx-take pids (fx- n 1))))
          (vector-set! sess 12 pids)
          (when (pair? pids) (vector-set! sess 7 (list-ref pids (fx- n 1))))
          (vector-set! sess 8 #t) (vector-set! sess 9 #f) (u32vector-set! (vector-ref sess 11) 0 0)
          (set! c.misses (fx+ c.misses 1))
          (values n 0 #f))
        (let* ((live-kv (vector-ref sess 12))
               (best-k #f) (best-anc #f) (best-len 0))
          ;; Find longest coherent EMMU-KV anchor matching BOTH `pids` and `sess[12]` (`Lean 4 Thm 14`)
          (when (list? live-kv)
            (hash-for-each
              (lambda (k a)
                (let ((alen (emmu-radix-anchor-prefix-len a))
                      (ptoks (emmu-radix-anchor-prefix-toks a)))
                  (when (and (fx> alen best-len) (fx< alen anc-len)
                             (%erx-toks-prefix? ptoks live-kv)
                             (%erx-toks-prefix? ptoks pids))
                    (set! best-k k)
                    (set! best-anc a)
                    (set! best-len alen))))
              c.anchors))
          (let ((saved 0) (resumed? #f) (parent-sid -1))
            (when (and best-anc best-k)
              ;; Touch LRU order in `Std.Cache`
              (let ((hit-sid (cache-store-lookup! c.store best-k now-ms)))
                (when (and (fixnum? hit-sid) (fx>= hit-sid 0))
                  (let-values (((rrc _rp _re _rt) (gdn-pool-restore-slot-async! pool hit-sid 0)))
                    (when (= rrc 0)
                      (gdn-pool-drain-tickets! pool)
                      (let ((delta (%erx-take (%erx-drop pids best-len) (fx- anc-len best-len))))
                        (when (pair? delta) (model-session-forward-hidden! sess delta)))
                      (set! saved best-len)
                      (set! resumed? #t)
                      (set! parent-sid hit-sid)
                      (set! c.hits (fx+ c.hits 1))
                      (set! c.saved-toks (fx+ c.saved-toks saved)))))))
            (unless resumed?
              (set! c.misses (fx+ c.misses 1))
              (model-session-reset! sess)
              (model-session-forward-hidden! sess (%erx-take pids anc-len)))
            ;; Insert fresh EMMU-KV anchor into `Std.Cache` (auto-evicts LRU slot via `on-evict!`!)
            (let* ((anc-toks (%erx-take pids anc-len))
                   (anc-hash (%erx-hash-toks anc-toks)))
              (unless (hash-get c.anchors anc-hash)
                ;; Evict 1 LRU slot ahead of snapshot if at capacity so `gdn-pool` stays within soft limit
                (when (fx>= (cache-store-live-count c.store) 3)
                  (cache-store-evict-lru! c.store now-ms 1))
                (let ((new-sid (gdn-pool-alloc-and-snapshot-async! pool parent-sid 1 (list-ref anc-toks (fx- anc-len 1)))))
                  (gdn-pool-drain-tickets! pool)
                  (when (fx>= new-sid 0)
                    (when (cache-store-insert! c.store anc-hash "emmu-radix-session" new-sid now-ms 0 0
                                               auto-evict?: #t update-payload?: #f)
                      (hash-put! c.anchors anc-hash (emmu-radix-anchor new-sid anc-toks anc-len)))))))
            ;; Forward suffix `[anc-len .. n-2]` and prime `sess[7]`
            (let* ((rem (%erx-drop pids anc-len)) (rlen (length rem)) (pf (fx- rlen 1)))
              (when (fx> pf 0) (model-session-forward-hidden! sess (%erx-take rem pf)))
              (vector-set! sess 12 pids)
              (vector-set! sess 7 (list-ref rem (fx- rlen 1)))
              (vector-set! sess 8 #t) (vector-set! sess 9 #f) (u32vector-set! (vector-ref sess 11) 0 0)
              (values n saved resumed?))))))))
