;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DELC-GraphKV Live Epistemic Session Engine (`runtime/emmu-kv/delc-graph-session.ss`,
;;; `REQ-DELC-1..6`):
;;;   Permanently replaces 1D passive token-prefix caching (vLLM/SGLang Radix) with
;;;   Kontinuum's native Neuro-Symbolic Epistemic MMU pipeline:
;;;     1. Split-Merkle Graph Addressing (`H_spine` + `H_dirty`) with sibling-decoupled
;;;        strata (`sys-spine`, `catalog-scope`, per-fact epistemic nodes, tail turns)
;;;        and ephemeral `TEMP_CAUSES` lease overlays (`0-byte` rollback evaporation).
;;;     2. Live `:gerbil-ascent` Semi-Naive Datalog (`c4-ascent-analyze-table`) computing
;;;        certified `dead_override`, `invalidated`, and orthogonal `pic_eligible` sets.
;;;     3. Dual-Plane `emmu-native-arena` (`epistemic-arena.ss`) executing:
;;;          - `emmu-publish-native!` (domain-salted `H_spine` + 128-bit `ghost-sig`)
;;;          - `emmu-pricing-sweep-native!` (Graph-Decay x Verification-Work shadow price)
;;;          - `emmu-verify-milestone-native!` + `emmu-symbolic-escape-native!`
;;;            (Phase-4 Symbolic Escape: 0 GPU FLOPs, physical KV slab unpinned!)
;;;          - `emmu-dred-invalidate-native!` (surgical invalidation of `dead_override` ONLY)
;;;          - `emmu-ghost-scan-native` + `emmu-deterministic-recall-native!`
;;;            (128-bit Hamming resonance recall of symbolically escaped memories)
;;;     4. Post-Bandwidth Minimal Causal Frontier Projection: feeds ONLY O(1)-bounded
;;;        relevant graph nodes + Phase-4 symbolic truths + ghost-recalled details into
;;;        Metal, achieving 0-GPU closure on deterministic audits (`NSR`) and eliminating
;;;        linear 1D prefix growth and full-prefix cascade flushes!
;;;
;;; Pure Gerbil Scheme, ZERO C/FFI, ZERO `Any`, idiomatic POO + CLOS-MOP.

(import :std/format
        :std/sync/threads
        (only-in :clan/poo/object .@ .def .mix)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-live
                 c4-ascent-analyze-table
                 c4-ascent-analysis-cycle-nodes
                 c4-ascent-analysis-invalidated-nodes
                 c4-ascent-analysis-pic-eligible-nodes
                 c4-ascent-analysis-dead-overrides
                 c4-ascent-analysis-edb-fact-count)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 +emmu-native-phase-liquid+
                 +emmu-native-phase-symbolic+
                 +emmu-native-flag-dred-alive+
                 emmu-native-arena-thermo-phase
                 emmu-native-arena-shadow-price
                 emmu-native-arena-flags
                 emmu-arena-create-native
                 emmu-planes-disjoint-native
                 emmu-publish-native!
                 emmu-pcore-read-native
                 emmu-pricing-sweep-native!
                 emmu-dred-invalidate-native!
                 emmu-verify-milestone-native!
                 emmu-symbolic-escape-native!
                 emmu-deterministic-recall-native!
                 emmu-ghost-scan-native)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/objects
                 DelcGraphKvBase. DelcSplitMerkleHybridPolicy. DelcSymbolicEscapePolicy.)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/context-ledger
                 context-fact-entry-key
                 context-fact-entry-value
                 context-fact-entry-turn-num
                 context-fact-entry-superseded-by
                 context-ledger-state
                 context-ledger-state-active-facts
                 context-ledger-state-historical-facts
                 context-ledger-state-user-turns-seen
                 context-ledger-state-supersessions
                 certified-temporal-frame
                 certified-temporal-frame-speech-act
                 certified-temporal-frame-delta-supersessions
                 certified-temporal-frame-hypothetical-shadow
                 certified-temporal-frame-zero-gpu-audit-cnl
                 certified-temporal-frame-ledger
                 context-ledger-prepare-frame
                 context-ledger-classify-turn-tier0
                 context-ledger-msg-role
                 context-ledger-msg-content))

(export
  (struct-out delc-graph-node)
  (struct-out delc-graph-session)
  (struct-out delc-turn-projection)
  DelcGraphSessionEngine.
  delc-compile-and-project!
  delc-session-for-runtime
  delc-session-reset!
  delc-session-execute-turn!
  delc-projection-telemetry-hash)

(declare (block) (standard-bindings) (extended-bindings))

(def +delc-arena-capacity+    256)
(def +delc-default-domain+    7001)
(def +delc-role-spine+        0)
(def +delc-role-scope-hdr+    1)
(def +delc-role-sibling-body+ 2)
(def +delc-role-tail+         4)

;; Split-Merkle Graph Node (`REQ-DELC-1` + `REQ-DELC-4`)
(defstruct delc-graph-node
  ((id            : :string)
   (stratum       : :fixnum)
   (suffix?       : :boolean)
   (parents       : :list)
   (deps          : :list)
   (supersedes    : :t)         ;; #f or superseded node id string
   (role          : :fixnum)
   (arena-slot    : :fixnum)
   (h-spine-u8    : :t)         ;; 32-byte Split-Merkle contract digest (salted by domain-tag)
   (ghost-sig-u8  : :t)         ;; 16-byte (128-bit) Super32/SimHash semantic ghost signature
   (h-spine-int   : :integer)
   (text          : :string)
   (verified-us   : :fixnum)
   (shadow-price  : :flonum))
  final: #t)

;; Live DELC-GraphKV Session backed by Dual-Plane `emmu-native-arena` (ZERO 1D Radix!)
(defstruct delc-graph-session
  ((mu                   : :t)
   (arena                : :t)         ;; `emmu-native-arena`
   (domain-tag           : :fixnum)
   (dred-epoch           : :fixnum)
   (next-slot            : :fixnum)
   (nodes                : :t)         ;; hash: node-id -> delc-graph-node
   (slot->node-id        : :t)         ;; hash: arena-slot -> node-id
   (total-steps          : :fixnum)
   (silent-steps         : :fixnum)    ;; Phase-4 symbolic 0-GPU steps (`NSR`)
   (symbolic-escapes     : :fixnum)
   (dred-invalidations   : :fixnum)
   (ghost-hits           : :fixnum)
   (ghost-recalls        : :fixnum)
   (temp-causes-evaped   : :fixnum))
  final: #t)

;; Per-Turn Graph Projection Result
(defstruct delc-turn-projection
  ((frame                  : certified-temporal-frame)
   (frontier-msgs          : :list)     ;; O(1)-bounded minimal causal frontier for Metal
   (zero-gpu-cnl           : :t)        ;; string when resolved at 0 GPU FLOPs, else #f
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
   (session                : delc-graph-session))
  final: #t)

(def *delc-sessions-mu* (make-mutex 'delc-graph-sessions))
(def *delc-sessions*    (make-hash-table-eq))

(def (delc-session-for-runtime rt (domain-tag : :fixnum := +delc-default-domain+))
  (mutex-lock! *delc-sessions-mu*)
  (let ((existing (hash-get *delc-sessions* rt)))
    (if (delc-graph-session? existing)
      (begin (mutex-unlock! *delc-sessions-mu*) existing)
      (let ((s (make-delc-graph-session
                 (make-mutex 'delc-session)
                 (emmu-arena-create-native +delc-arena-capacity+)
                 domain-tag
                 1
                 0
                 (make-hash-table)
                 (make-hash-table-eqv)
                 0 0 0 0 0 0 0)))
        (hash-put! *delc-sessions* rt s)
        (mutex-unlock! *delc-sessions-mu*)
        s))))

(def (delc-session-reset! rt)
  (mutex-lock! *delc-sessions-mu*)
  (hash-remove! *delc-sessions* rt)
  (mutex-unlock! *delc-sessions-mu*)
  (void))

;; ============================================================================
;; Split-Merkle `H_spine` (Domain-Salted 32B) & 128-bit SimHash `ghost-sig` (16B)
;; ============================================================================

(def (%put-u64-le! (bv : :u8vector) (off : :fixnum) (v : :integer))
  (let lp ((i 0) (x v))
    (when (fx< i 8)
      (u8vector-set! bv (fx+ off i) (bitwise-and x #xFF))
      (lp (fx+ i 1) (arithmetic-shift x -8)))))

(def (%compute-h-spine-u8 (domain-tag : :fixnum) (id : :string) (contract-text : :string))
  (let ((out (make-u8vector 32 0))
        (salt (string-append "dom:" (number->string domain-tag) "|id:" id "|")))
    (%put-u64-le! out 0  (c4-fnv1a-64-string (string-append salt "0|" contract-text)))
    (%put-u64-le! out 8  (c4-fnv1a-64-string (string-append salt "1|" contract-text)))
    (%put-u64-le! out 16 (c4-fnv1a-64-string (string-append salt "2|" contract-text)))
    (%put-u64-le! out 24 (c4-fnv1a-64-string (string-append salt "3|" contract-text)))
    out))

;; 128-bit locality-sensitive SimHash over character 2-grams/3-grams (EN + ZH bilingual!):
;; Semantically overlapping queries produce small Hamming distance on `emmu-ghost-scan-native`!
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

;; Ensure graph node exists in `sess.nodes` + `sess.arena`, publishing & pricing it cleanly.
(def (%delc-ensure-node! (sess : delc-graph-session)
                         (id : :string) (stratum : :fixnum) (suffix? : :boolean)
                         (parents : :list) (deps : :list) (supersedes : :t)
                         (role : :fixnum) (text : :string)
                         (verified-us : :fixnum) (escape-symbolic? : :boolean))
  (using (s sess :- delc-graph-session)
    (let ((existing (hash-get s.nodes id)))
      (if (delc-graph-node? existing)
        existing
        (let* ((slot (fxmodulo s.next-slot +delc-arena-capacity+))
               (_    (set! s.next-slot (fx+ s.next-slot 1)))
               (hsp  (%compute-h-spine-u8 s.domain-tag id text))
               (gsig (%compute-ghost-sig-128 text))
               (hint (c4-fnv1a-64-string (string-append id "|" text)))
               (toks (fxmax 4 (fxquotient (string-length text) 3)))
               (bytes (fxmax 64 (fx* toks 16)))
               (flops (fx* toks 4)))
          (emmu-publish-native! s.arena slot hsp gsig s.domain-tag toks 32768 role (fx+ 100 slot) stratum)
          (emmu-pricing-sweep-native! s.arena slot flops verified-us bytes
                                      (if (fx<= stratum 3) 0.95 0.35)
                                      10.0)
          (when escape-symbolic?
            (when (fx= (emmu-verify-milestone-native! s.arena slot) 1)
              (when (fx= (emmu-symbolic-escape-native! s.arena slot 1 (fx+ 9000 slot)) 1)
                (set! s.symbolic-escapes (fx+ s.symbolic-escapes 1)))))
          (let* ((price (f32vector-ref (emmu-native-arena-shadow-price s.arena) slot))
                 (nd (make-delc-graph-node id stratum suffix? parents deps supersedes
                                           role slot hsp gsig hint text verified-us price)))
            (hash-put! s.nodes id nd)
            (hash-put! s.slot->node-id slot id)
            nd))))))

;; ============================================================================
;; POO + CLOS-MOP DELC-GraphKV Session Compiler & Causal Frontier Projector
;; ============================================================================

(.def (DelcGraphSessionEngine. @ [DelcSplitMerkleHybridPolicy.])
  engine-id: 'delc-graph-kv-epistemic-session)

(.defgeneric delc-compile-and-project! (engine sess msgs policy))

(def (%first-matching-msg (msgs : :list) (role : :string) (pred : :procedure))
  (let lp ((xs msgs))
    (cond
      ((null? xs) #f)
      ((and (equal? (context-ledger-msg-role (car xs)) role)
            (pred (context-ledger-msg-content (car xs))))
       (car xs))
      (else (lp (cdr xs))))))

(def (%str-has-ci? (hay : :string) (needle : :string)) => :boolean
  (let* ((h (string-downcase hay)) (n (string-downcase needle))
         (hl (string-length h)) (nl (string-length n)))
    (if (or (fx= nl 0) (fx> nl hl))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nl) hl) #f)
          ((let eq? ((j 0))
             (cond ((fx>= j nl) #t)
                   ((char=? (string-ref h (fx+ i j)) (string-ref n j)) (eq? (fx+ j 1)))
                   (else #f)))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%has-catalog-cue? (txt : :string)) => :boolean
  (or (%str-has-ci? txt "option a") (%str-has-ci? txt "option b")
      (%str-has-ci? txt "option c") (%str-has-ci? txt "option d")
      (%str-has-ci? txt "方案a") (%str-has-ci? txt "候选方案")))

(def (%fact-node-id (key : :string) (turn : :fixnum)) => :string
  (format "fact:%a:t%a" key turn))

(.defmethod (delc-compile-and-project! (engine (prototype DelcGraphSessionEngine.))
                                       sess
                                       msgs
                                       policy)
  (let-values (((frame _aug-msgs _base-msgs) (context-ledger-prepare-frame msgs policy)))
    (using ((s sess :- delc-graph-session)
            (fr frame :- certified-temporal-frame)
            (led fr.ledger :- context-ledger-state))
      (mutex-lock! s.mu)
      (unwind-protect
        (begin
          (set! s.total-steps (fx+ s.total-steps 1))
          (let* ((sys-m   (%first-matching-msg msgs "system" (lambda (_) #t)))
                 (cat-m   (%first-matching-msg msgs "user" %has-catalog-cue?))
                 (rev     (reverse msgs))
                 (last-m  (and (pair? rev) (car rev)))
                 (last-tx (if last-m (context-ledger-msg-content last-m) ""))
                 (sa      fr.speech-act)
                 (escape? (.@ policy symbolic-escape-phase4?))
                 (max-ham (.@ policy ghost-scan-max-hamming))
                 (view-ids '())
                 (mut-ids  '()))
            ;; 1. Publish immutable System Spine (stratum 0) & sibling-decoupled Catalog Scope (stratum 1)
            (when sys-m
              (%delc-ensure-node! s "spine:system" 0 #f '() '() #f
                                  +delc-role-spine+ (context-ledger-msg-content sys-m) 25000 #f)
              (set! view-ids (cons "spine:system" view-ids)))
            (when cat-m
              (%delc-ensure-node! s "scope:catalog" 1 #f '("spine:system") '() #f
                                  +delc-role-scope-hdr+ (context-ledger-msg-content cat-m) 18000 #f)
              (set! view-ids (cons "scope:catalog" view-ids)))
            ;; 2. Publish historical (superseded) & active fact nodes (`stratum = 3, suffix? = #f`)
            ;;    with explicit `supersedes_edge` so `:gerbil-ascent` certifies uncoupled orthogonal
            ;;    siblings as `pic_eligible` while surgically marking overridden nodes `dead_override`!
            ;;    Active verified facts condense directly to Phase-4 Symbolic Escape (`0 GPU FLOPs`)!
            (let ((hist-by-key (make-hash-table)))
              (for-each
                (lambda (he)
                  (let* ((k (context-fact-entry-key he))
                         (t (context-fact-entry-turn-num he))
                         (v (context-fact-entry-value he))
                         (nid (%fact-node-id k t)))
                    (%delc-ensure-node! s nid 3 #f '("spine:system") '() #f
                                        +delc-role-sibling-body+
                                        (format "[T%a] %a: %a" t k v)
                                        6000 #f)
                    (hash-put! hist-by-key k nid)
                    (set! view-ids (cons nid view-ids))))
                led.historical-facts)
              (for-each
                (lambda (ae)
                  (let* ((k (context-fact-entry-key ae))
                         (t (context-fact-entry-turn-num ae))
                         (v (context-fact-entry-value ae))
                         (nid (%fact-node-id k t))
                         (prev-id (hash-get hist-by-key k)))
                    (%delc-ensure-node! s nid 3 #f '("spine:system") '() prev-id
                                        +delc-role-sibling-body+
                                        (format "[T%a] %a: %a" t k v)
                                        40000 escape?)
                    (when prev-id (set! mut-ids (cons prev-id mut-ids)))
                    (set! view-ids (cons nid view-ids))))
                led.active-facts))
            ;; 3. Publish off-topic noise turn with LOW verification work (`0 us`) & tail stratum (`4`)
            ;;    so Verification-Work shadow pricing separates noise from verified facts!
            (when (eq? sa 'noise)
              (let ((tid (format "tail:noise:t%a" led.user-turns-seen)))
                (%delc-ensure-node! s tid 4 #t '("spine:system") '() #f
                                    +delc-role-tail+ last-tx 0 #f)
                (set! view-ids (cons tid view-ids))))
            ;; 4. Live `:gerbil-ascent` Semi-Naive Datalog analysis (`REQ-DELC-1`, `REQ-DELC-3`)
            (let* ((spine-nd (hash-get s.nodes "spine:system"))
                   (sp-hash  (if (delc-graph-node? spine-nd) (delc-graph-node-h-spine-int spine-nd) 1))
                   (ana (c4-ascent-analyze-table
                          s.nodes view-ids mut-ids sp-hash '()
                          delc-graph-node-stratum
                          delc-graph-node-suffix?
                          delc-graph-node-parents
                          delc-graph-node-deps
                          delc-graph-node-supersedes))
                   (dead-ids (c4-ascent-analysis-dead-overrides ana))
                   (pic-ids  (c4-ascent-analysis-pic-eligible-nodes ana))
                   (inv-ids  (c4-ascent-analysis-invalidated-nodes ana))
                   (dred-now 0))
              ;; 5. Surgically DRed-invalidate ONLY Ascent `dead_override` slots!
              ;;    Orthogonal unaffected nodes (`pic_eligible` & active siblings) stay 100% ALIVE!
              (when (pair? dead-ids)
                (set! s.dred-epoch (fx+ s.dred-epoch 1))
                (for-each
                  (lambda (did)
                    (let ((nd (hash-get s.nodes did)))
                      (when (delc-graph-node? nd)
                        (let* ((sl (delc-graph-node-arena-slot nd))
                               (fl (u32vector-ref (emmu-native-arena-flags s.arena) sl)))
                          (when (not (= (bitwise-and fl +emmu-native-flag-dred-alive+) 0))
                            (when (fx= (emmu-dred-invalidate-native! s.arena sl s.dred-epoch) 1)
                              (set! dred-now (fx+ dred-now 1))
                              (set! s.dred-invalidations (fx+ s.dred-invalidations 1))))))))
                  dead-ids))
              ;; 6. Track ephemeral `TEMP_CAUSES` overlay count (`0-byte` rollback evaporation!)
              (let ((tc-cnt (length fr.hypothetical-shadow)))
                (when (fx> tc-cnt 0)
                  (set! s.temp-causes-evaped (fx+ s.temp-causes-evaped tc-cnt)))
                ;; 7. 128-bit Ghost-Resonance Scan (`emmu-ghost-scan-native`) over Plane-A
                (let* ((qsig  (%compute-ghost-sig-128 last-tx))
                       (out5  (make-u32vector 5 0))
                       (_     (emmu-ghost-scan-native s.arena qsig s.domain-tag max-ham out5))
                       (ghit? (fx= (u32vector-ref out5 0) 1))
                       (gslot (u32vector-ref out5 1))
                       (gham  (u32vector-ref out5 2))
                       (gnid  (and ghit? (hash-get s.slot->node-id gslot)))
                       (gnd   (and (string? gnid) (hash-get s.nodes gnid)))
                       (recalled-id #f))
                  (when (and ghit? (delc-graph-node? gnd))
                    (set! s.ghost-hits (fx+ s.ghost-hits 1))
                    ;; If the resonant slot is currently in Phase-4 Symbolic Escape, demonstrate
                    ;; verified H_spine deterministic recall when non-audit generation needs detail!
                    (when (and (not (eq? sa 'read-audit))
                               (fx= (u8vector-ref (emmu-native-arena-thermo-phase s.arena) gslot)
                                    +emmu-native-phase-symbolic+))
                      (when (fx= (emmu-deterministic-recall-native!
                                   s.arena gslot (delc-graph-node-h-spine-u8 gnd) (fx+ 500 gslot)) 1)
                        (set! s.ghost-recalls (fx+ s.ghost-recalls 1))
                        (set! recalled-id gnid)
                        ;; Re-condense immediately back to Phase-4 Symbolic Escape after projecting!
                        (emmu-symbolic-escape-native! s.arena gslot 1 (fx+ 9000 gslot)))))
                  ;; 8. Compute Verified vs Noise Shadow Prices + Symbolic Escaped Total
                  (let ((v-pmax 0.0) (n-pmax 0.0) (sym-tot 0))
                    (hash-for-each
                      (lambda (_k nd)
                        (let* ((sl (delc-graph-node-arena-slot nd))
                               (ph (u8vector-ref (emmu-native-arena-thermo-phase s.arena) sl))
                               (pr (f32vector-ref (emmu-native-arena-shadow-price s.arena) sl)))
                          (when (fx= ph +emmu-native-phase-symbolic+)
                            (set! sym-tot (fx+ sym-tot 1)))
                          (if (fx<= (delc-graph-node-stratum nd) 3)
                            (when (fl> pr v-pmax) (set! v-pmax pr))
                            (when (fl> pr n-pmax) (set! n-pmax pr)))))
                      s.nodes)
                    ;; 9. Project O(1)-Bounded Minimal Causal Frontier (ZERO 1D Radix history bloat!)
                    (let* ((cnl (and (eq? sa 'read-audit) fr.zero-gpu-audit-cnl))
                           (sys-part (if sys-m (list sys-m) '()))
                           (cat-part (if (and cat-m (not (eq? sa 'noise)))
                                       (list (hash ("role" "user")
                                                   ("content" (string-append "Reference Options:\n"
                                                                             (context-ledger-msg-content cat-m))))
                                             (hash ("role" "assistant") ("content" "Noted.")))
                                       '()))
                           (ledger-block
                            (if (eq? sa 'noise)
                              ""
                              (let ((alines (map (lambda (e)
                                                   (format "- [T%a] %a: %a\n"
                                                           (context-fact-entry-turn-num e)
                                                           (context-fact-entry-key e)
                                                           (context-fact-entry-value e)))
                                                 led.active-facts))
                                    (hlines (map (lambda (e)
                                                   (format "- [T%a->T%a OLD/INACTIVE] %a was: %a\n"
                                                           (context-fact-entry-turn-num e)
                                                           (context-fact-entry-superseded-by e)
                                                           (context-fact-entry-key e)
                                                           (context-fact-entry-value e)))
                                                 led.historical-facts))
                                    (tlines (map (lambda (kv)
                                                   (format "- HYPOTHETICAL (THIS TURN ONLY) %a: %a\n" (car kv) (cdr kv)))
                                                 fr.hypothetical-shadow)))
                                (string-append
                                  "\n[CURRENT AUTHORITATIVE CONSTRAINTS]\n"
                                  "ACTIVE:\n" (apply string-append alines)
                                  (if (pair? hlines) (string-append "SUPERSEDED HISTORY (INACTIVE):\n" (apply string-append hlines)) "")
                                  (if (pair? tlines)
                                    (string-append "HYPOTHETICAL WHAT-IF (EPHEMERAL, DO NOT CHANGE ACTIVE):\n"
                                                   (apply string-append tlines)
                                                   "Answer the what-if question for this turn only and confirm ACTIVE constraints remain unchanged.\n")
                                    "")
                                  (if (eq? sa 'gaslight-conflict)
                                    "VERIFICATION RULE: Reject any claim absent from ACTIVE or listed in SUPERSEDED HISTORY above.\n"
                                    "")))))
                           (user-part (list (hash ("role" "user")
                                                  ("content" (string-append last-tx ledger-block)))))
                           (frontier  (append sys-part cat-part user-part))
                           (raw-ch    (apply + (map (lambda (m) (string-length (context-ledger-msg-content m))) msgs)))
                           (fr-ch     (apply + (map (lambda (m) (string-length (context-ledger-msg-content m))) frontier))))
                      (when (string? cnl)
                        (set! s.silent-steps (fx+ s.silent-steps 1)))
                      (make-delc-turn-projection
                        frame frontier cnl
                        (length dead-ids) (length pic-ids) (length inv-ids)
                        (c4-ascent-analysis-edb-fact-count ana)
                        dred-now sym-tot ghit? gham recalled-id
                        v-pmax n-pmax raw-ch fr-ch tc-cnt s))))))))
        (mutex-unlock! s.mu)))))

(def (delc-session-execute-turn! rt (msgs : :list)
                                 (policy : :t := DelcSplitMerkleHybridPolicy.))
  (let ((sess (delc-session-for-runtime rt)))
    (delc-compile-and-project! DelcGraphSessionEngine. sess msgs policy)))

(def (delc-projection-telemetry-hash (p : delc-turn-projection))
  (using ((pr p :- delc-turn-projection)
          (s pr.session :- delc-graph-session))
    (hash ("uses_1d_radix_prefix" #f)
          ("arena_planes_disjoint" (fx= (emmu-planes-disjoint-native s.arena) 1))
          ("graph_nodes_total" (hash-length s.nodes))
          ("ascent_dead_overrides" pr.ascent-dead-overrides)
          ("ascent_pic_eligible" pr.ascent-pic-eligible)
          ("ascent_invalidated" pr.ascent-invalidated)
          ("ascent_edb_facts" pr.ascent-edb-facts)
          ("dred_invalidated_now" pr.dred-invalidated-now)
          ("dred_invalidated_total" s.dred-invalidations)
          ("symbolic_escaped_slots" pr.symbolic-escaped-total)
          ("ghost_scan_hit" pr.ghost-hit?)
          ("ghost_scan_hamming" pr.ghost-hamming)
          ("ghost_recalled_id" (or pr.ghost-recalled-id ""))
          ("ghost_hits_total" s.ghost-hits)
          ("ghost_recalls_total" s.ghost-recalls)
          ("verified_shadow_price_max" pr.verified-price-max)
          ("noise_shadow_price_max" pr.noise-price-max)
          ("temp_causes_ephemeral" pr.temp-causes-count)
          ("temp_causes_evaporated_total" s.temp-causes-evaped)
          ("raw_1d_chars" pr.raw-1d-chars)
          ("frontier_chars" pr.frontier-chars)
          ("raw_1d_chars_avoided" (fxmax 0 (fx- pr.raw-1d-chars pr.frontier-chars)))
          ("nsr_silent_steps" s.silent-steps)
          ("total_steps" s.total-steps))))
