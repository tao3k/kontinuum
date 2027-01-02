;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DELC-GraphKV Session Records, Tenant Registry, Cryptographic Spine/Ghost
;;; Signatures, and Shadow-Price Arena Slot Allocator
;;; (`runtime/emmu-kv/delc-graph-session-arena.ss`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/std/lease/memory-floor-governor memory-floor-governor?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 +emmu-direct-phase-symbolic+
                 +emmu-direct-flag-dred-alive+
                 emmu-direct-arena-capacity
                 emmu-direct-arena-seq-ver
                 emmu-direct-arena-domain-tag
                 emmu-direct-arena-epoch-gen
                 emmu-direct-arena-ghost-sig
                 emmu-direct-arena-thermo-phase
                 emmu-direct-arena-shadow-price
                 emmu-direct-arena-flags
                 emmu-arena-create-direct
                 emmu-publish-direct!
                 emmu-pricing-sweep-direct!
                 emmu-verify-milestone-direct!
                 emmu-symbolic-escape-direct!
                 emmu-firewall-quarantined-direct)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/context-ledger
                 context-fact-entry-turn-num
                 certified-temporal-frame)
        (only-in :tao3k/kontinuum/reasoning/evidence/semantic-speech-act-router
                 semantic-open-ledger-create)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/delc-jtms-superposition
                 delc-idwr-wave-verdict
                 delc-pillar2-turn-metrics
                 delc-jtms-store-create)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-hmac-sha256))

(export
  +delc-arena-capacity+
  +delc-default-domain+
  +delc-role-spine+
  +delc-role-scope-hdr+
  +delc-role-sibling-body+
  +delc-role-tail+
  (struct-out delc-graph-node)
  (struct-out delc-graph-session)
  (struct-out delc-turn-projection)
  *delc-floor-gov-box*
  delc-session-attach-floor-governor!
  delc-session-make-custom-capacity
  delc-session-for-runtime
  delc-session-reset!
  delc-compute-h-spine-u8
  %compute-ghost-sig-128
  %hamming128-u8
  %delc-evict-slot-mappings!
  %delc-allocate-slot!
  %delc-ensure-node!
  %delc-symbolic-ghost-scan
  %sort-entries-by-turn)

(declare (block) (standard-bindings) (extended-bindings))

(def +delc-arena-capacity+    256)
(def +delc-default-domain+    7001)
(def +delc-role-spine+        0)
(def +delc-role-scope-hdr+    1)
(def +delc-role-sibling-body+ 2)
(def +delc-role-tail+         4)

;; Split-Merkle Graph Node (`REQ-DELC-1`, `REQ-DELC-4`, `REQ-DELC-7`)
(defstruct delc-graph-node
  ((id            : :string)
   (stratum       : :fixnum)
   (suffix?       : :boolean)
   (parents       : :list)
   (deps          : :list)
   (supersedes    : :t)
   (role          : :fixnum)
   (arena-slot    : :fixnum)
   (h-spine-u8    : :t)
   (ghost-sig-u8  : :t)
   (h-spine-int   : :integer)
   (text          : :string)
   (verified-us   : :fixnum)
   (shadow-price  : :flonum))
  transparent: #t final: #t)

;; Live DELC-GraphKV Session backed by Dual-Plane `emmu-direct-arena` (ZERO 1D Radix!)
(defstruct delc-graph-session
  ((mu                         : :t)
   (arena                      : :t)
   (capacity                   : :fixnum)
   (domain-tag                 : :fixnum)
   (dred-epoch                 : :fixnum)
   (next-slot                  : :fixnum)
   (nodes                      : :t)
   (slot->node-id              : :t)
   (active-temp-causes         : :list)
   (temp-lease-epoch           : :fixnum)
   (open-ledger                : :t)
   (jtms-store                 : :t)
   (total-steps                : :fixnum)
   (silent-steps               : :fixnum)
   (symbolic-escapes           : :fixnum)
   (dred-invalidations         : :fixnum)
   (ghost-hits                 : :fixnum)
   (ghost-recalls              : :fixnum)
   (temp-causes-evaped         : :fixnum)
   (shadow-evictions           : :fixnum)
   (eviction-fail-closed       : :fixnum)
   (quarantine-blocked-escapes : :fixnum))
  transparent: #t final: #t)

;; Per-Turn Graph Projection Result
(defstruct delc-turn-projection
  ((frame                  : certified-temporal-frame)
   (frontier-msgs          : :list)
   (zero-gpu-cnl           : :t)
   (ascent-dead-overrides  : :fixnum)
   (ascent-pic-eligible    : :fixnum)
   (ascent-invalidated     : :fixnum)
   (ascent-edb-facts       : :fixnum)
   (dred-invalidated-now   : :fixnum)
   (symbolic-escaped-total : :fixnum)
   (ghost-hit?             : :boolean)
   (ghost-hamming          : :fixnum)
   (ghost-recalled-id      : :t)
   (verified-price-max     : :flonum)
   (noise-price-max        : :flonum)
   (raw-1d-chars           : :fixnum)
   (frontier-chars         : :fixnum)
   (temp-causes-count      : :fixnum)
   (semantic-gate-mode     : :symbol)
   (semantic-margin-bp     : :fixnum)
   (idwr-verdict           : delc-idwr-wave-verdict)
   (pillar2-metrics        : delc-pillar2-turn-metrics)
   (session                : delc-graph-session))
  transparent: #t final: #t)

(def *delc-sessions-mu*   (make-completion-fifo-gate 'delc-graph-sessions))
(def *delc-sessions*      (make-hash-table-eq))
(def *delc-floor-gov-box* (make-atomic-box #f))

(def (delc-session-attach-floor-governor! fg (slab-id : :symbol := 'delc-session)) => :boolean
  (cond
    ((not fg) (atomic-box-set! *delc-floor-gov-box* #f (memory-order release)) #t)
    ((memory-floor-governor? fg)
     (atomic-box-set! *delc-floor-gov-box* (cons fg slab-id) (memory-order release)) #t)
    (else #f)))

(defrules %with-delc-sessions-lock ()
  ((_ body ...) (with-completion-fifo-gate *delc-sessions-mu* body ...)))

(def (delc-session-make-custom-capacity (capacity : :fixnum)
                                        (domain-tag : :fixnum := +delc-default-domain+))
  (let ((cap (fxmax 4 capacity)))
    (make-delc-graph-session
      (make-completion-fifo-gate 'delc-session) (emmu-arena-create-direct cap) cap domain-tag 1 0
      (make-hash-table) (make-hash-table-eqv) '() 0
      (semantic-open-ledger-create) (delc-jtms-store-create) 0 0 0 0 0 0 0 0 0 0)))

(def (delc-session-for-runtime rt (domain-tag : :fixnum := +delc-default-domain+))
  (%with-delc-sessions-lock
    (let* ((by-dom (or (hash-get *delc-sessions* rt)
                       (let ((t (make-hash-table-eqv))) (hash-put! *delc-sessions* rt t) t)))
           (existing (hash-get by-dom domain-tag)))
      (if (delc-graph-session? existing) existing
        (let ((s (delc-session-make-custom-capacity +delc-arena-capacity+ domain-tag)))
          (hash-put! by-dom domain-tag s) s)))))

(def (delc-session-reset! rt)
  (%with-delc-sessions-lock (hash-remove! *delc-sessions* rt))
  (void))

;; Split-Merkle Keyed Cryptographic `H_spine` (HMAC-SHA256, 32B) & SimHash `ghost-sig` (16B)
(def +delc-hmac-kdf-salt+ (string->bytes "kontinuum:delc:h-spine:kdf:v1"))

(def (delc-compute-h-spine-u8 (domain-tag : :fixnum) (id : :string) (contract-text : :string)) => :u8vector
  (let ((k-dom (host-crypto-hmac-sha256 +delc-hmac-kdf-salt+ (string->bytes (string-append "domain:" (number->string domain-tag)))))
        (msg   (string->bytes (string-append "spine|id:" id "|ctx:" contract-text))))
    (host-crypto-hmac-sha256 k-dom msg)))

(def (%compute-ghost-sig-128 (text : :string))
  (let* ((s    (string-downcase text))
         (n    (string-length s))
         (acc  (make-s32vector 128 0))
         (add-gram!
          (lambda (g)
            (let ((h1 (c4-fnv1a-64-string (string-append "g1|" g)))
                  (h2 (c4-fnv1a-64-string (string-append "g2|" g))))
              (let lp ((b 0))
                (when (fx< b 64)
                  (let ((d1 (if (not (= (bitwise-and (arithmetic-shift h1 (fx- 0 b)) 1) 0)) 1 -1))
                        (d2 (if (not (= (bitwise-and (arithmetic-shift h2 (fx- 0 b)) 1) 0)) 1 -1)))
                    (s32vector-set! acc b (fx+ (s32vector-ref acc b) d1))
                    (s32vector-set! acc (fx+ b 64) (fx+ (s32vector-ref acc (fx+ b 64)) d2))
                    (lp (fx+ b 1)))))))))
    (if (fx< n 2)
      (add-gram! s)
      (let lp ((i 0))
        (when (fx<= (fx+ i 2) n)
          (add-gram! (substring s i (fx+ i 2)))
          (when (fx<= (fx+ i 3) n)
            (add-gram! (substring s i (fx+ i 3))))
          (lp (fx+ i 1)))))
    (let ((sig (make-u8vector 16 0)))
      (let lp ((byte-i 0))
        (when (fx< byte-i 16)
          (let ((val (let blp ((bit 0) (v 0))
                       (if (fx>= bit 8)
                         v
                         (blp (fx+ bit 1)
                              (if (fx>= (s32vector-ref acc (fx+ (fx* byte-i 8) bit)) 0)
                                (bitwise-ior v (arithmetic-shift 1 bit))
                                v))))))
            (u8vector-set! sig byte-i val)
            (lp (fx+ byte-i 1)))))
      sig)))

(def (%popcnt8 (b : :fixnum)) => :fixnum
  (let lp ((x (bitwise-and b #xFF)) (c 0))
    (if (fx= x 0) c (lp (bitwise-and x (fx- x 1)) (fx+ c 1)))))

(def (%hamming128-u8 (a : :u8vector) (aoff : :fixnum) (b : :u8vector)) => :fixnum
  (let lp ((i 0) (acc 0))
    (if (fx>= i 16)
      acc
      (lp (fx+ i 1)
          (fx+ acc (%popcnt8 (bitwise-xor (u8vector-ref a (fx+ aoff i))
                                          (u8vector-ref b i))))))))

;; ============================================================================
;; Shadow-Price Victim Slot Allocator & Symbolic Ghost Scan (`REQ-DELC-7`)
;; ============================================================================

(def (%delc-evict-slot-mappings! (s : delc-graph-session) (slot : :fixnum))
  (let ((old-id (hash-get s.slot->node-id slot)))
    (when (string? old-id)
      (hash-remove! s.nodes old-id)
      (hash-remove! s.slot->node-id slot))))

(def (%delc-allocate-slot! (s : delc-graph-session))
  (let ((cap s.capacity))
    (if (fx< s.next-slot cap)
      (let ((sl s.next-slot))
        (set! s.next-slot (fx+ s.next-slot 1))
        sl)
      (let* ((fl-v (emmu-direct-arena-flags s.arena))
             (pr-v (emmu-direct-arena-shadow-price s.arena))
             (dead-victim
              (let lp ((i 0))
                (cond
                  ((fx>= i cap) #f)
                  ((= (bitwise-and (u32vector-ref fl-v i) +emmu-direct-flag-dred-alive+) 0) i)
                  (else (lp (fx+ i 1)))))))
        (if (fixnum? dead-victim)
          (begin
            (%delc-evict-slot-mappings! s dead-victim)
            (set! s.shadow-evictions (fx+ s.shadow-evictions 1))
            dead-victim)
          (let lp ((i 0) (best-sl #f) (best-pr +inf.0))
            (if (fx>= i cap)
              (if (fixnum? best-sl)
                (begin
                  (%delc-evict-slot-mappings! s best-sl)
                  (set! s.shadow-evictions (fx+ s.shadow-evictions 1))
                  best-sl)
                (begin
                  (set! s.eviction-fail-closed (fx+ s.eviction-fail-closed 1))
                  #f))
              (let* ((nid (hash-get s.slot->node-id i))
                     (nd  (and (string? nid) (hash-get s.nodes nid))))
                (if (and (delc-graph-node? nd)
                         (fx>= (delc-graph-node-stratum nd) 4))
                  (let ((pr (f32vector-ref pr-v i)))
                    (if (fl< pr best-pr)
                      (lp (fx+ i 1) i pr)
                      (lp (fx+ i 1) best-sl best-pr)))
                  (lp (fx+ i 1) best-sl best-pr))))))))))

(def (%delc-ensure-node! (sess : delc-graph-session)
                         (id : :string) (stratum : :fixnum) (suffix? : :boolean)
                         (parents : :list) (deps : :list) (supersedes : :t)
                         (role : :fixnum) (text : :string)
                         (verified-us : :fixnum) (escape-symbolic? : :boolean))
  (using (s sess :- delc-graph-session)
    (let ((existing (hash-get s.nodes id)))
      (if (delc-graph-node? existing)
        (begin
          (when (and (string? supersedes) (not (string? (delc-graph-node-supersedes existing))))
            (delc-graph-node-supersedes-set! existing supersedes))
          existing)
        (let ((slot (%delc-allocate-slot! s)))
          (if (not (fixnum? slot))
            #f
            (let* ((hsp  (delc-compute-h-spine-u8 s.domain-tag id text))
                   (gsig (%compute-ghost-sig-128 text))
                   (hint (c4-fnv1a-64-string (string-append id "|" text)))
                   (toks (fxmax 4 (fxquotient (string-length text) 3)))
                   (bytes (fxmax 64 (fx* toks 16)))
                   (flops (fx* toks 4)))
              (emmu-publish-direct! s.arena slot hsp gsig s.domain-tag toks 32768 role (fx+ 100 slot) stratum)
              (emmu-pricing-sweep-direct! s.arena slot flops verified-us bytes
                                          (if (fx<= stratum 3) 0.95 0.35)
                                          10.0)
              (when escape-symbolic?
                (when (fx= (emmu-verify-milestone-direct! s.arena slot) 1)
                  (if (fx= (emmu-symbolic-escape-direct! s.arena slot 1 (fx+ 9000 slot)) 1)
                    (set! s.symbolic-escapes (fx+ s.symbolic-escapes 1))
                    (when (fx= (emmu-firewall-quarantined-direct s.arena) 1)
                      (set! s.quarantine-blocked-escapes (fx+ s.quarantine-blocked-escapes 1))))))
              (let* ((price (f32vector-ref (emmu-direct-arena-shadow-price s.arena) slot))
                     (nd (make-delc-graph-node id stratum suffix? parents deps supersedes
                                               role slot hsp gsig hint text verified-us price)))
                (hash-put! s.nodes id nd)
                (hash-put! s.slot->node-id slot id)
                nd))))))))

(def (%delc-symbolic-ghost-scan (s : delc-graph-session) (query-sig : :u8vector) (max-ham : :fixnum))
  (let* ((a     s.arena)
         (cap   (emmu-direct-arena-capacity a))
         (seq-v (emmu-direct-arena-seq-ver a))
         (dom-v (emmu-direct-arena-domain-tag a))
         (gen-v (emmu-direct-arena-epoch-gen a))
         (ph-v  (emmu-direct-arena-thermo-phase a))
         (fl-v  (emmu-direct-arena-flags a))
         (gs-v  (emmu-direct-arena-ghost-sig a)))
    (let lp ((i 0) (found? #f) (best-sl 0) (best-h 129) (best-nd #f))
      (if (fx>= i cap)
        (values found? best-sl (if found? best-h 128) best-nd)
        (let* ((s0  (u32vector-ref seq-v i))
               (dom (u32vector-ref dom-v i))
               (gen (u32vector-ref gen-v i))
               (ph  (u8vector-ref ph-v i))
               (fl  (u32vector-ref fl-v i))
               (nid (hash-get s.slot->node-id i))
               (nd  (and (string? nid) (hash-get s.nodes nid))))
          (if (and (= (bitwise-and s0 3) 0)
                   (not (= (bitwise-and fl +emmu-direct-flag-dred-alive+) 0))
                   (fx= dom s.domain-tag)
                   (fx> gen 0)
                   (fx= ph +emmu-direct-phase-symbolic+)
                   (delc-graph-node? nd)
                   (fx= (delc-graph-node-stratum nd) 3))
            (let ((d (%hamming128-u8 gs-v (fx* i 16) query-sig)))
              (if (and (fx<= d max-ham) (fx< d best-h))
                (lp (fx+ i 1) #t i d nd)
                (lp (fx+ i 1) found? best-sl best-h best-nd)))
            (lp (fx+ i 1) found? best-sl best-h best-nd)))))))

(def (%sort-entries-by-turn (xs : :list)) => :list
  (let lp ((rem xs) (acc '()))
    (if (null? rem)
      acc
      (let ((e (car rem)))
        (lp (cdr rem)
            (let ins ((ys acc))
              (cond
                ((null? ys) (list e))
                ((fx<= (context-fact-entry-turn-num e) (context-fact-entry-turn-num (car ys)))
                 (cons e ys))
                (else (cons (car ys) (ins (cdr ys)))))))))))
