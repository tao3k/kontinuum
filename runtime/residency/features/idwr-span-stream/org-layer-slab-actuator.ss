;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/org-layer-slab-actuator
;;;
;;; Thin Physical GPU/Host-RAM `"EMKV2"` Slab Actuator consuming native
;;; `:clan/poo` C4 Org Object Layers (`Runtime.Residency` `+idwr-span-stream`).
;;;
;;; Clean Responsibility Boundary:
;;;   - ALL Org parsing, `:clan/poo` C4 object-layer composition, precedence-list
;;;     linearization (`org-layer-precedence-chain`), checkpoint boundary planning
;;;     (`org-layer-select-checkpoints`), and hit-layer estimation live strictly
;;;     in `Runtime.InferenceContext` (`features/org-gql-context/org-layer-envelope`
;;;     & `features/kv-hit-lattice/structural-kv-policy`).
;;;   - This module ONLY executes physical 1-CB `"EMKV2"` mounts, zero-extra-GEMM
;;;     boundary captures, and O(1) Host-RAM pool eviction when a POO layer in the
;;;     C4 precedence list is replaced (`P5 -> P5'` or `P2 -> P2'`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-encode-chat-tokens
                 model-session-reset!
                 model-session-prefill-delta!
                 model-session-continue-encoded-with-anchor!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-pos
                 gpu-prog-restore-oopp-cursors!)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/kv-hit-lattice/structural-kv-policy
                 +structural-kv-min-anchor-tokens+)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-layer-envelope
                 ics-resolved-turn-envelope
                 ics-resolved-turn-envelope?
                 ics-resolved-turn-envelope-has-org-structure?
                 ics-resolved-turn-envelope-has-org-c4-layers?
                 ics-resolved-turn-envelope-tenant-tag
                 ics-resolved-turn-envelope-top-org-layer
                 ics-resolved-turn-envelope-doc-key
                 ics-resolved-turn-envelope-canonical-prefix-boundaries
                 org-layer-precedence-chain
                 org-layer-select-checkpoints)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
                 ics-discover-gpu-topology)
        (only-in "../../epistemic-emmu-kv-slab-codec.ss"
                 ics-direct-live-mount-emkv2-transient!)
        "./structural-kv-trigger.ss")

(export
  org-layer-evict-superseded-slabs!
  org-layer-evict-superseded-on-live-prefix!
  org-layer-capture-live-boundary!
  org-layer-capture-completed-top!
  org-layer-try-mount-longest-prefix!
  org-layer-prefill-and-capture-boundaries!)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%lcp-len (a : :list) (b : :list) (lim : :fixnum)) => :fixnum
  (let lp ((xs a) (ys b) (k 0 :- :fixnum)) => :fixnum
    (if (or (fx>= k lim) (null? xs) (null? ys))
      k
      (if (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum))
        (lp (cdr xs) (cdr ys) (fx+ k 1))
        k))))

(def (%take-range (xs : :list) (lo : :fixnum) (hi : :fixnum)) => :list
  (let dr ((cur xs) (i 0))
    (if (or (fx>= i lo) (null? cur))
      (let tk ((c cur) (k (fx- hi lo)) (acc '()))
        (if (or (fx<= k 0) (null? c)) (reverse acc) (tk (cdr c) (fx- k 1) (cons (car c) acc))))
      (dr (cdr cur) (fx+ i 1)))))

(def (%take-k (xs : :list) (k : :fixnum)) => :list
  (%take-range xs 0 k))

;; O(1) Host-RAM Pool Eviction of Superseded Downstream Checkpoints:
;; when POO layer `k` changes (`P5 -> P5'` or `P2 -> P2'`) within the SAME
;; document/operator branch (`doc-key`), drops stale `"EMKV2"` entries extending
;; past `matched-tok-len` (zero stale pollution!), while PRESERVING sibling
;; operator branches (`Op A` vs `Op B`) that share an ancestor `L_0`!
(def (org-layer-evict-superseded-slabs!
       (pool : structural-kv-pool)
       (tenant-tag : :fixnum)
       (incoming-layers : :list)
       (matched-tok-len : :fixnum)
       (pids : :list)
       (doc-key : :string := "")) => :fixnum
  (if (or (not (structural-kv-pool? pool)) (null? incoming-layers))
    0
    (using (p pool :- structural-kv-pool)
      (let ((live-set (make-hash-table))
            (evicted  0)
            (kept     '()))
        (for-each
          (lambda (lay)
            (hash-put! live-set (:- (.@ lay layer-digest) :string) #t))
          incoming-layers)
        (for-each
          (lambda (e)
            (let* ((en   (:- e structural-anchor-emkv2-entry))
                   (et   (structural-anchor-emkv2-entry-tenant-tag en))
                   (edig (structural-anchor-emkv2-entry-anchor-digest en))
                   (edk  (structural-anchor-emkv2-entry-doc-key en))
                   (elen (structural-anchor-emkv2-entry-tok-len en))
                   (etks (structural-anchor-emkv2-entry-toks en))
                   (same-doc? (or (fx= (string-length doc-key) 0)
                                  (fx= (string-length edk) 0)
                                  (string=? edk doc-key))))
              (if (and same-doc?
                       (fx= et tenant-tag)
                       (fx> matched-tok-len 0)
                       (fx> elen matched-tok-len)
                       (not (hash-key? live-set edig))
                       (fx= (%lcp-len etks pids matched-tok-len) matched-tok-len))
                (begin
                  (set! p.host-anchor-bytes
                        (max 0 (- p.host-anchor-bytes (structural-anchor-emkv2-entry-byte-size en))))
                  (set! evicted (fx+ evicted 1)))
                (set! kept (cons en kept)))))
          p.anchor-emkv2s)
        (when (fx> evicted 0)
          (set! p.anchor-emkv2s (reverse kept))
          (atomic-fxbox-fetch-add! p.dred-invalidations-b evicted (memory-order acquire-release)))
        evicted))))

;; Live GPU `mode-0-prefix` Surgical DReD Eviction (Theorem 15):
;; When a structural edit / bitemporal contract tightening rewinds live GPU KV
;; (`live-lcp < old-slab-len`) on the same `doc-key`, immediately evicts all
;; superseded Host-RAM `"EMKV2"` zombie slabs extending past `live-lcp` while
;; preserving shared `L_0` (`elen <= live-lcp`) and all sibling operators!
;; On monotone appends (`live-lcp >= elen`), returns `0` with ZERO spurious evictions.
(def (org-layer-evict-superseded-on-live-prefix!
       (pool : structural-kv-pool)
       (env : :t)
       (pids : :list)
       (live-lcp : :fixnum)) => :fixnum
  (if (or (not (structural-kv-pool? pool))
          (not (ics-resolved-turn-envelope? env))
          (not (ics-resolved-turn-envelope-has-org-c4-layers? env))
          (fx<= live-lcp 0))
    0
    (let* ((top    (ics-resolved-turn-envelope-top-org-layer env))
           (layers (org-layer-precedence-chain top))
           (ttag   (ics-resolved-turn-envelope-tenant-tag env))
           (dkey   (ics-resolved-turn-envelope-doc-key env)))
      (org-layer-evict-superseded-slabs! pool ttag layers live-lcp pids dkey))))

;; Zero-extra-GEMM capture of the deepest completed `:clan/poo` C4 Object Layer
;; right at `live-lcp` during a `mode-0-prefix` multi-turn continuation (so that
;; if the worker switches to another operator/program and later returns, ALL
;; prior rounds of this session restore in ONE 1-CB `"EMKV2"` blit!).
(def (org-layer-capture-live-boundary!
       (pool : structural-kv-pool) rt prog
       (env : ics-resolved-turn-envelope)
       (think? : :boolean)
       (pids : :list) (n-pids : :fixnum)
       (live-lcp : :fixnum)) => :boolean
  (if (or (not (structural-kv-pool? pool))
          (not prog)
          (not (ics-resolved-turn-envelope? env))
          (not (ics-resolved-turn-envelope-has-org-c4-layers? env))
          ;; Explicit `:EMUU_STRATUM:` Evolution sessions already capture `L_top`
          ;; cleanly at the end of every round via `org-layer-capture-completed-top!`,
          ;; so capturing `L_{n-2}` again would duplicate 300+ MiB Host-RAM slabs.
          (ics-resolved-turn-envelope-has-org-structure? env)
          (fx< live-lcp +structural-kv-min-anchor-tokens+)
          (fx>= live-lcp (fx- n-pids 1)))
    #f
    (using (p pool :- structural-kv-pool)
      (let* ((top    (ics-resolved-turn-envelope-top-org-layer env))
             (layers (org-layer-precedence-chain top))
             (ttag   (ics-resolved-turn-envelope-tenant-tag env))
             (dkey   (ics-resolved-turn-envelope-doc-key env))
             (n-lays (length layers)))
        (if (fx< n-lays 2)
          #f
          ;; Pick the deepest pre-tail C4 layer (`L_{n-2}`) and capture if not yet in pool!
          (let* ((cand  (list-ref layers (fx- n-lays 2)))
                 (ldig  (:- (.@ cand layer-digest) :string))
                 (have? (let lp ((xs p.anchor-emkv2s))
                          (cond ((null? xs) #f)
                                ((and (fx= (structural-anchor-emkv2-entry-tenant-tag (car xs)) ttag)
                                      (string=? (structural-anchor-emkv2-entry-anchor-digest (car xs)) ldig))
                                 #t)
                                (else (lp (cdr xs)))))))
            (if have?
              #f
              (let* ((pwire (:- (.@ cand prefix-wire) :string))
                     (apids (model-session-encode-chat-tokens rt pwire think?))
                     (tlen  (if (list? apids) (%lcp-len apids pids live-lcp) 0)))
                (if (and (fx>= tlen +structural-kv-min-anchor-tokens+)
                         (fx<= tlen live-lcp)
                         (fx>= (:- (gpu-prog-pos prog) :fixnum) tlen))
                  (let ((ok? (structural-kv-capture-origin-anchor!
                               pool prog ttag ldig (%take-k pids tlen) tlen dkey)))
                    (if ok? #t #f))
                  #f)))))))))

;; Zero-extra-GEMM post-prefill capture of the completed top `:clan/poo` C4
;; Object Layer (trimming the trailing chat-template generation suffix so
;; `%lcp-len` matches 100% identically when the next round appends assistant +
;; delta turns, enabling 1-CB `"EMKV2"` restore across interleaved operators!).
;; For explicit `:EMUU_STRATUM:` multi-turn Evolution sessions, replaces any
;; older shorter checkpoint belonging to the SAME `doc-key` (`O(1)` Host-RAM
;; per operator across unbounded rounds — preserving shared `L_0` and all
;; sibling operators!).
(def (org-layer-capture-completed-top!
       (pool : structural-kv-pool) prog
       (env : ics-resolved-turn-envelope)
       (pids : :list) (n-pids : :fixnum)) => :boolean
  (let* ((gpos (if prog (:- (gpu-prog-pos prog) :fixnum) 0))
         (lim  (fxmin gpos (fx- n-pids 1)))
         (tot  (fx- lim 6)))
    (if (or (not (structural-kv-pool? pool))
            (not prog)
            (not (ics-resolved-turn-envelope? env))
            (not (ics-resolved-turn-envelope-has-org-c4-layers? env))
            ;; Hierarchical canonical-prefix queries share `P_0 ⊂ P_1 ⊂ ... ⊂ P_d` across
            ;; queries; skip capturing ephemeral query tails so Host-RAM stays bounded and
            ;; dedicated to reusable hierarchical prefix boundaries (`Theorem 118`)!
            (pair? (ics-resolved-turn-envelope-canonical-prefix-boundaries env))
            (fx< tot +structural-kv-min-anchor-tokens+))
      #f
      (using (p pool :- structural-kv-pool)
        (let* ((top  (ics-resolved-turn-envelope-top-org-layer env))
               (ttag (ics-resolved-turn-envelope-tenant-tag env))
               (dkey (ics-resolved-turn-envelope-doc-key env))
               (ldig (:- (.@ top layer-digest) :string))
               (ok?  (structural-kv-capture-origin-anchor!
                       pool prog ttag ldig (%take-k pids tot) tot dkey)))
          (when (and ok?
                     (ics-resolved-turn-envelope-has-org-structure? env)
                     (fx> (string-length dkey) 0))
            ;; Supersede any stale checkpoint of this SAME `doc-key` whose digest is
            ;; neither `ldig` nor an active C4 prefix layer (zero zombie slabs even on shorter edits!).
            (let ((live-set (make-hash-table))
                  (kept '())
                  (freed 0))
              (for-each
                (lambda (lay)
                  (hash-put! live-set (:- (.@ lay layer-digest) :string) #t))
                (org-layer-precedence-chain top))
              (for-each
                (lambda (e)
                  (let* ((en   (:- e structural-anchor-emkv2-entry))
                         (edig (structural-anchor-emkv2-entry-anchor-digest en)))
                    (if (and (fx= (structural-anchor-emkv2-entry-tenant-tag en) ttag)
                             (string=? (structural-anchor-emkv2-entry-doc-key en) dkey)
                             (not (string=? edig ldig))
                             (or (fx< (structural-anchor-emkv2-entry-tok-len en) tot)
                                 (not (hash-key? live-set edig))))
                      (set! freed (+ freed (structural-anchor-emkv2-entry-byte-size en)))
                      (set! kept (cons en kept)))))
                p.anchor-emkv2s)
              (when (> freed 0)
                (set! p.anchor-emkv2s (reverse kept))
                (set! p.host-anchor-bytes (max 0 (- p.host-anchor-bytes freed))))))
          (if ok? #t #f))))))

;; Physical 1-CB `"EMKV2"` mount for the deepest matching unchanged `:clan/poo`
;; C4 Object Layer (O(1) digest lookup, zero extra tokenizations!).
(def (org-layer-try-mount-longest-prefix!
       (pool : structural-kv-pool) prog
       (env : ics-resolved-turn-envelope)
       (pids : :list) (n-pids : :fixnum)
       (best-live : :fixnum))
  (if (or (not (structural-kv-pool? pool))
          (not prog)
          (not (ics-resolved-turn-envelope? env))
          (not (ics-resolved-turn-envelope-has-org-c4-layers? env))
          (fx<= n-pids 1))
    (values 0 0 0)
    (using (p pool :- structural-kv-pool)
      (let* ((top    (ics-resolved-turn-envelope-top-org-layer env))
             (layers (org-layer-precedence-chain top))
             (n-lays (length layers))
             (ttag   (ics-resolved-turn-envelope-tenant-tag env))
             (dkey   (ics-resolved-turn-envelope-doc-key env))
             (ancs   p.anchor-emkv2s))
        (if (or (null? layers) (null? ancs))
          (values 0 0 n-lays)
          (let ((anc-ht (make-hash-table)))
            (for-each
              (lambda (e)
                (let ((en (:- e structural-anchor-emkv2-entry)))
                  (when (fx= (structural-anchor-emkv2-entry-tenant-tag en) ttag)
                    (hash-put! anc-ht (structural-anchor-emkv2-entry-anchor-digest en) en))))
              ancs)
            ;; Scan arbitrary-depth hierarchical canonical prefix boundaries from deepest `d` down to `1`
            ;; and mount the deepest cached origin-aligned `"EMKV2"` checkpoint in O(1) (`Theorems 118-119`)!
            (let* ((cpfx-bounds (ics-resolved-turn-envelope-canonical-prefix-boundaries env))
                   (cpfx-hit
                    (let lp-b ((rev-b (reverse cpfx-bounds)))
                      (if (null? rev-b)
                        #f
                        (let* ((b    (car rev-b))
                               (bdig (:- (cadr b) :string))
                               (cand (hash-get anc-ht bdig)))
                          (if (and cand
                                   (let ((elen (structural-anchor-emkv2-entry-tok-len cand)))
                                     (and (fx< elen n-pids)
                                          (fx> elen best-live)
                                          (fx= (%lcp-len (structural-anchor-emkv2-entry-toks cand) pids elen) elen))))
                            (cons (:- (car b) :fixnum) cand)
                            (lp-b (cdr rev-b))))))))
              (if cpfx-hit
                (let* ((hit-lvl (:- (car cpfx-hit) :fixnum))
                       (hit-ent (:- (cdr cpfx-hit) structural-anchor-emkv2-entry))
                       (tlen    (structural-anchor-emkv2-entry-tok-len hit-ent)))
                  (with-catch
                    (lambda (_e)
                      (atomic-fxbox-fetch-add! p.faults-b 1 (memory-order acquire-release))
                      (values 0 0 n-lays))
                    (lambda ()
                      (let* ((tb0  (%now-ms))
                             (topo (ics-discover-gpu-topology prog)))
                        (let-values (((m-ok? _tb)
                                      (ics-direct-live-mount-emkv2-transient!
                                        prog topo
                                        (structural-anchor-emkv2-entry-raw-u8 hit-ent)
                                        (structural-anchor-emkv2-entry-toks hit-ent))))
                          (if (not m-ok?)
                            (values 0 0 n-lays)
                            (begin
                              (gpu-prog-restore-oopp-cursors! prog tlen #f #f)
                              (set! p.seq (fx+ p.seq 1))
                              (set! (structural-anchor-emkv2-entry-last-use-seq hit-ent) p.seq)
                              (set! p.last-hit-mode 'mode-1a-canonical-prefix)
                              (set! p.last-blit-ms (flmax 0.0 (fl- (%now-ms) tb0)))
                              (set! p.last-dred-inv 0)
                              (atomic-fxbox-fetch-add! p.mode1a-hits-b 1 (memory-order acquire-release))
                              (atomic-fxbox-fetch-add! p.emkv2-anchor-hits-b 1 (memory-order acquire-release))
                              (atomic-fxbox-fetch-add! p.structural-saved-toks-b tlen (memory-order acquire-release))
                              (values tlen hit-lvl n-lays))))))))
                (let lp-lay ((rev (reverse layers)))
                  (if (null? rev)
                    (values 0 0 n-lays)
                    (let* ((lay  (car rev))
                           (ldig (:- (.@ lay layer-digest) :string))
                           (lidx (:- (.@ lay layer-index) :fixnum))
                           (cand (hash-get anc-ht ldig))
                           (hit  (and cand
                                      (let ((elen (structural-anchor-emkv2-entry-tok-len cand)))
                                        (and (fx< elen n-pids)
                                             (fx> elen best-live)
                                             (fx= (%lcp-len (structural-anchor-emkv2-entry-toks cand) pids elen) elen)
                                             cand)))))
                      (if (not hit)
                        (lp-lay (cdr rev))
                        (let* ((tlen (structural-anchor-emkv2-entry-tok-len hit))
                               (evc  (org-layer-evict-superseded-slabs! pool ttag layers tlen pids dkey)))
                          (with-catch
                            (lambda (_e)
                              (atomic-fxbox-fetch-add! p.faults-b 1 (memory-order acquire-release))
                              (values 0 0 n-lays))
                            (lambda ()
                              (let* ((tb0  (%now-ms))
                                     (topo (ics-discover-gpu-topology prog)))
                                (let-values (((m-ok? _tb)
                                              (ics-direct-live-mount-emkv2-transient!
                                                prog topo
                                                (structural-anchor-emkv2-entry-raw-u8 hit)
                                                (structural-anchor-emkv2-entry-toks hit))))
                                  (if (not m-ok?)
                                    (values 0 0 n-lays)
                                    (begin
                                      (gpu-prog-restore-oopp-cursors! prog tlen #f #f)
                                      (set! p.seq (fx+ p.seq 1))
                                      (set! (structural-anchor-emkv2-entry-last-use-seq hit) p.seq)
                                      (set! p.last-hit-mode 'mode-1a-c4-layer-prefix)
                                      (set! p.last-blit-ms (flmax 0.0 (fl- (%now-ms) tb0)))
                                      (set! p.last-dred-inv evc)
                                      (atomic-fxbox-fetch-add! p.mode1a-hits-b 1 (memory-order acquire-release))
                                      (atomic-fxbox-fetch-add! p.emkv2-anchor-hits-b 1 (memory-order acquire-release))
                                      (atomic-fxbox-fetch-add! p.structural-saved-toks-b tlen (memory-order acquire-release))
                                      (values tlen (fx+ lidx 1) n-lays))))))))))))))))))))

;; Physical zero-extra-GEMM segmented prefill capturing `"EMKV2"` checkpoints at
;; the `:clan/poo` C4 boundary layers selected by `Runtime.InferenceContext`
;; (`org-layer-select-checkpoints`). Lazy `prefix-wire` slots are ONLY forced on
;; the selected checkpoint layers!
(def (org-layer-prefill-and-capture-boundaries!
       (pool : structural-kv-pool) rt prog
       (env : ics-resolved-turn-envelope)
       (think? : :boolean)
       (pids : :list) (n-pids : :fixnum)
       (start-pos : :fixnum) (new-anc : :fixnum) (snap-mt! : :t))
  (let* ((all-sel  (if (and (ics-resolved-turn-envelope? env)
                            (ics-resolved-turn-envelope-has-org-c4-layers? env))
                     (org-layer-select-checkpoints
                       (ics-resolved-turn-envelope-top-org-layer env))
                     '()))
         ;; For explicit `:EMUU_STRATUM:` Evolution sessions, capture ONLY the shared
         ;; Stratum-0 Domain Anchor `L_0` (marked with `doc-key = ""` so it is shared
         ;; across all operators!), while `org-layer-capture-completed-top!` maintains
         ;; the single latest per-operator `L_top(doc-key)` in O(1) Host RAM!
         ;; For plain Org programs (`P1..P5`), capture all `<= 4` paragraph boundaries!
         (str-evo? (and (ics-resolved-turn-envelope? env)
                        (ics-resolved-turn-envelope-has-org-structure? env)))
         (layers   (if (and str-evo? (pair? all-sel))
                     (list (car all-sel))
                     all-sel))
         (ttag     (if (ics-resolved-turn-envelope? env)
                     (ics-resolved-turn-envelope-tenant-tag env) 1))
         (dkey     (cond
                     (str-evo? "")
                     ((ics-resolved-turn-envelope? env) (ics-resolved-turn-envelope-doc-key env))
                     (else "")))
         (tot      (fxmax 0 (fx- n-pids 1)))
         (min-step +structural-kv-min-anchor-tokens+)
         (cpfx-bs  (if (ics-resolved-turn-envelope? env)
                     (ics-resolved-turn-envelope-canonical-prefix-boundaries env) '()))
         ;; Declarative Hierarchical Canonical Prefix Capture:
         ;; When explicit `:EMUU_PREFIX_LEVEL: 1..d` boundaries (`cpfx-bs`) exist on a
         ;; Star-Causal Org document, capture ONLY those declarative boundaries (`P_1..P_d`)
         ;; instead of redundantly capturing `L_0` (which prevents 2x Host-RAM thrashing on
         ;; large SWA models while covering `system + Stratum-0 Anchor + Stratum-1 L0/Ontology`
         ;; in ONE single zero-extra-GEMM checkpoint!).
         (bnds-0   (if (and str-evo? (pair? cpfx-bs))
                     '()
                     (let lp ((xs layers) (prev start-pos) (acc '()))
                       (if (null? xs)
                         (reverse acc)
                         (let* ((lay   (car xs))
                                (pwire (:- (.@ lay prefix-wire) :string))
                                (apids (model-session-encode-chat-tokens rt pwire think?))
                                (tlen  (if (list? apids) (%lcp-len apids pids tot) 0)))
                           (if (and (fx>= tlen min-step)
                                    (fx>= (fx- tlen prev) 16)
                                    (fx< tlen tot))
                             (lp (cdr xs) tlen
                                 (cons (cons tlen (:- (.@ lay layer-digest) :string)) acc))
                             (lp (cdr xs) prev acc)))))))
         (bnds     (if (null? cpfx-bs)
                     bnds-0
                     (let lp-cp ((bs cpfx-bs)
                                 (lastp (if (pair? bnds-0) (:- (caar (reverse bnds-0)) :fixnum) start-pos))
                                 (acc (reverse bnds-0)))
                       (if (null? bs)
                         (reverse acc)
                         (let* ((b     (car bs))
                                (bdig  (:- (cadr b) :string))
                                (bwire (:- (caddr b) :string))
                                (apids (model-session-encode-chat-tokens rt bwire think?))
                                (blen  (if (list? apids) (%lcp-len apids pids tot) 0)))
                           (if (and (fx>= blen min-step)
                                    (fx>= (fx- blen lastp) 16)
                                    (fx< blen tot))
                             (lp-cp (cdr bs) blen (cons (cons blen bdig) acc))
                             (lp-cp (cdr bs) lastp acc))))))))
    (if (null? bnds)
      (model-session-continue-encoded-with-anchor! rt pids start-pos new-anc snap-mt!)
      (begin
        (when (fx= start-pos 0)
          (model-session-reset! rt))
        (let lp-seg ((xs bnds) (cur start-pos))
          (if (null? xs)
            (let-values (((t _st)
                          (model-session-continue-encoded-with-anchor!
                            rt pids cur (fxmax cur new-anc) snap-mt!)))
              (values (:- t :fixnum) start-pos))
            (let* ((bpos (:- (caar xs) :fixnum))
                   (ldig (:- (cdar xs) :string))
                   (seg  (%take-range pids cur bpos))
                   (rc   (model-session-prefill-delta! rt seg tot)))
              (if (and (fixnum? rc) (fx< rc 0))
                (begin
                  (model-session-reset! rt)
                  (values rc 0))
                (begin
                  (when (fx= (:- (gpu-prog-pos prog) :fixnum) bpos)
                    (structural-kv-capture-origin-anchor!
                      pool prog ttag ldig (%take-k pids bpos) bpos dkey))
                  (lp-seg (cdr xs) bpos))))))))))
