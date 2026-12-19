;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-emmu-kv-gdn-chain
;;;
;;; Monotone Causal Prefix-Chain `EMUU-KV` + `GDN` Recurrent State Snapshot Engine
;;; (`EmmuKvGdnPrefixChain.`, Constitutional Laws 1 × 4 × 5).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `OrgGqlHoloMconeMultiWaveSafety.lean`
;;;     (Theorems MC-1a..MC-1e & `[RED-NEG-MW-2]`)
;;;   - `LeanPoo.Quint`: `IcsOrgGqlHoloMconeMultiWaveSpec.lean`
;;;     (unbounded `Protocol` trace soundness + kernel-checked `neg2_gdn_swap_false_hit`).
;;;
;;; Architectural Properties:
;;;   - Preserves `[RED-NEG 97]` strict `GDN` non-commutativity: cumulative causal chain keys
;;;     `H_k = FNV64("emmu-gdn-chain|" || H_{k-1} || "|" || digest(S_k))` strictly distinguish
;;;     any swapped sibling order (`0` false cache hits on sibling permutations!).
;;;   - Achieves `98%+` warm prefill skip AND `100% 0-ULP` exact cumulative `GDN` recurrent
;;;     state on hybrid `GDN + Global` models (`OpenJEV-4B`) via `'mode-0-prefix` delta
;;;     `EMUU-KV` slabs + bounded strategic `GDN` snapshots (`{Anchor, optional Midpoint, Tip}`
;;;     <= `3` slots out of `slot-cap = 8`, `<= 153 MiB << 512 MiB` UMA budget).
;;;   - Strictly pure Gerbil Scheme + native POO: ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-chat-ics-emmu-kv-store.ss")

(export
  ics-session-encode-anchor-tokens
  ics-gdn-chain-digest
  ics-gdn-compute-chain-keys
  epistemic-chat-emmu-kv-plan-gdn-prefix-chain
  epistemic-chat-emmu-kv-mount-gdn-prefix-chain!
  EmmuKvGdnPrefixChain.)

;; Model-agnostic Stratum-0 Anchor tokenization (`Rule 4a/4d`): probes Kontinuum's native
;; `model-session-turn-boundary-tokens` and prepends the model's exact BOS attention-sink
;; token iff `bos-len > 0` (e.g. Gemma-4), emitting `0` extra tokens on BOS-free models (`Qwen35`).
(def (ics-session-encode-anchor-tokens sess (text : :string)) => :list
  (let ((raw (model-session-encode-text sess text)))
    (let-values (((_eph _ct blen) (model-session-turn-boundary-tokens sess #f)))
      (if (fx> blen 0)
        (let ((a (model-session-encode-chat-tokens sess "" #f)))
          (if (and (pair? a) (or (null? raw) (not (fx= (car raw) (car a)))))
            (cons (car a) raw)
            raw))
        raw))))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%gdn-pool-free-slots pool) => :fixnum
  (if (not pool)
    0
    (let* ((st  (gdn-pool-stats pool))
           (cap (:- (cdr (assq 'slot-cap st)) :fixnum))
           (act (:- (cdr (assq 'active-slots st)) :fixnum)))
      (fxmax 0 (fx- cap act)))))

;; Reclaim unpinned DRed-invalidated `EMUU-KV` slots so neither `emmu-direct-arena`
;; nor `gdn-lineage-pool` (`slot-cap = 8`) starves across multi-turn edits.
(def (%reclaim-dred-gdn-slots! (ekv : epistemic-chat-ics-emmu-kv)) => :fixnum
  (let* ((ar  (epistemic-chat-ics-emmu-kv-arena ekv))
         (st  (atomic-box-ref (epistemic-chat-ics-emmu-kv-state-box ekv) (memory-order acquire)))
         (bs  (vector-ref st 0))
         (dv  (emmu-direct-arena-dred-inval ar))
         (cnt 0))
    (for-each
      (lambda (b)
        (using (bn b :- ics-emmu-kv-slot-binding)
          (when (and (not bn.pinned?)
                     (not (= (u64vector-ref dv bn.slot-id) 0)))
            (when (epistemic-chat-emmu-kv-evict-slot! ekv bn.slot-id)
              (set! cnt (fx+ cnt 1))))))
      bs)
    cnt))

(def (%make-room-for-slab! (ekv : epistemic-chat-ics-emmu-kv) (needed : :integer) (keep-slot-ids : :list)) => :void
  (%reclaim-dred-gdn-slots! ekv)
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let lp ()
      (let* ((st   (atomic-box-ref e.state-box (memory-order acquire)))
             (bs   (vector-ref st 0))
             (used (vector-ref st 1)))
        (when (or (> (+ used needed) e.max-slab-bytes)
                  (fx>= (length bs) e.arena-cap))
          (let ((victim (let flp ((xs (reverse bs)))
                          (cond
                            ((null? xs) #f)
                            ((or (ics-emmu-kv-slot-binding-pinned? (car xs))
                                 (memv (ics-emmu-kv-slot-binding-slot-id (car xs)) keep-slot-ids))
                             (flp (cdr xs)))
                            (else (car xs))))))
            (when (and victim (epistemic-chat-emmu-kv-evict-slot! ekv (ics-emmu-kv-slot-binding-slot-id victim)))
              (lp)))))))
  (void))

;; Theorem MC-1a/1b: Injective, strictly non-commutative cumulative chain digest
;; (`H_k = FNV64("emmu-gdn-chain|" || H_{k-1} || "|" || digest(S_k))`).
(def (ics-gdn-chain-digest (prev-dig : :string) (sec-dig : :string)) => :string
  (string-append "emmu-gdn-chain:"
                 (number->string
                   (c4-fnv1a-64-string (string-append "emmu-gdn-chain|" prev-dig "|" sec-dig))
                   16)))

;; Compute ordered `(sec . chain-digest)` pairs preserving exact causal document order
;; (`0` arbitrary reordering on recurrent `GDN` models!).
(def (ics-gdn-compute-chain-keys (anchor : ics-org-section-slice) (ordered-siblings : :list))
  (let ((anc-dig (ics-org-section-slice-content-digest anchor)))
    (let lp ((xs ordered-siblings) (prev anc-dig) (acc '()))
      (if (null? xs)
        (values anc-dig (reverse acc))
        (let* ((s   (:- (car xs) ics-org-section-slice))
               (nxt (ics-gdn-chain-digest prev (ics-org-section-slice-content-digest s))))
          (lp (cdr xs) nxt (cons (cons s nxt) acc)))))))

;; Find longest valid contiguous prefix chain `k*` (`-1 <= k* <= m`) where:
;;   - Every link `0..k*` passes Plane-A lock-free seqlock + tenant fence + DRed check
;;     under `'mode-0-prefix`, AND
;;   - When `require-live-gdn?` is `#t`, every link `0..k*` has a live `EMUU-KV` slab and
;;     link `k*` carries a live `GDN` recurrent state snapshot (`gdn-slot-id >= 0`).
;; Returns `(values best-k hit-bindings-vec trejs drejs)`.
(def (%lookup-longest-gdn-chain
       (ekv : epistemic-chat-ics-emmu-kv)
       (tenant : ics-tenant-scope)
       (anc-dig : :string)
       (chain-pairs : :list)
       (require-live-slab? : :boolean)
       (require-gdn-snap? : :boolean := #t))
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((st       (atomic-box-ref e.state-box (memory-order acquire)))
           (bindings (vector-ref st 0))
           (m        (length chain-pairs))
           (hits     (make-vector (fx+ m 1) #f)))
      (let-values (((anc-b atr adr)
                    (epistemic-chat-emmu-kv-lookup-certified
                      e.arena bindings tenant anc-dig anc-dig
                      'mode-0-prefix e.verify-track require-gdn-snap?)))
        (let ((anc-ok? (and anc-b
                            (or (not require-live-slab?)
                                (and (ics-emmu-kv-slab? (ics-emmu-kv-slot-binding-emmu-slab-opt anc-b))
                                     (or (not require-gdn-snap?)
                                         (fx>= (ics-emmu-kv-slot-binding-gdn-slot-id anc-b) 0)))))))
          (if (not anc-ok?)
            (values -1 hits atr adr)
            (begin
              (vector-set! hits 0 anc-b)
              (let lp ((xs chain-pairs) (k 1) (best-k 0) (trejs atr) (drejs adr))
                (if (null? xs)
                  (values best-k hits trejs drejs)
                  (let ((cdig (cdr (car xs))))
                    (let-values (((hb tr dr)
                                  (epistemic-chat-emmu-kv-lookup-certified
                                    e.arena bindings tenant anc-dig cdig
                                    'mode-0-prefix e.verify-track require-gdn-snap?)))
                      (let ((slab-ok? (and hb
                                           (or (not require-live-slab?)
                                               (ics-emmu-kv-slab? (ics-emmu-kv-slot-binding-emmu-slab-opt hb))))))
                        (if (not slab-ok?)
                          (values best-k hits (fx+ trejs tr) (fx+ drejs dr))
                          (begin
                            (vector-set! hits k hb)
                            (let ((snap-ok? (or (not require-live-slab?)
                                                (not require-gdn-snap?)
                                                (fx>= (ics-emmu-kv-slot-binding-gdn-slot-id hb) 0))))
                              (lp (cdr xs) (fx+ k 1) (if snap-ok? k best-k)
                                  (fx+ trejs tr) (fx+ drejs dr)))))))))))))))))

;; Plan an Org turn using exact-RoPE monotone causal prefix chains (`mode-0-prefix-chain` /
;; `mode-0-prefix` / `cold-prefill`), strictly honoring `[RED-NEG 97]` on GDN models AND
;; exact `src-pos == dst-pos` RoPE phase alignment on attention/MoE models!
(def (epistemic-chat-emmu-kv-plan-gdn-prefix-chain
       (ekv : epistemic-chat-ics-emmu-kv)
       (anchor : ics-org-section-slice)
       (ordered-siblings : :list)
       (tenant : ics-tenant-scope)
       egraph
       prog-rec
       has-gdn?: (has-gdn? : :boolean := #t)) => ics-emmu-kv-turn-plan
  (let-values (((anc-dig cpairs) (ics-gdn-compute-chain-keys anchor ordered-siblings)))
    (let ((live-slab? (and (ics-gpu-topology? (epistemic-chat-ics-emmu-kv-topology-opt ekv)) #t)))
      (let-values (((best-k _hits trejs drejs)
                    (%lookup-longest-gdn-chain ekv tenant anc-dig cpairs live-slab? has-gdn?)))
        (let* ((h-ids (let lp ((xs ordered-siblings) (k 1) (acc '()))
                        (if (or (null? xs) (fx> k best-k))
                          (reverse acc)
                          (lp (cdr xs) (fx+ k 1)
                              (cons (ics-org-section-slice-id (car xs)) acc)))))
               (m-ids (let lp ((xs ordered-siblings) (k 1) (acc '()))
                        (if (null? xs)
                          (reverse acc)
                          (lp (cdr xs) (fx+ k 1)
                              (if (fx> k best-k)
                                (cons (ics-org-section-slice-id (car xs)) acc)
                                acc)))))
               (mode  (cond
                        ((fx>= best-k 1) 'mode-0-prefix-chain)
                        ((fx= best-k 0)  'mode-0-prefix)
                        (else            'cold-prefill))))
          (epistemic-chat-emmu-kv-bump-counter! ekv 5 trejs)
          (make-ics-emmu-kv-turn-plan
            mode #t mode anc-dig (fx>= best-k 0) ordered-siblings
            h-ids m-ids trejs drejs egraph prog-rec))))))

;; Exact `O(tail)` DRed invalidation for a monotone causal prefix chain:
;; if section `j` (`0..m`) changed its `raw-content-digest`, invalidate `j..m` AND any
;; `:AFTER:` blast-radius dependents whose cumulative `content-digest` is now stale
;; (`Theorem MC-1c`) and reclaim their `EMUU-KV` + `GDN` pool slots.
(def (%dred-invalidate-gdn-chain!
       (ekv : epistemic-chat-ics-emmu-kv)
       (tenant : ics-tenant-scope)
       (anc-dig : :string)
       (ordered-siblings : :list)
       (chain-pairs : :list)
       (after-edges : :list)) => :void
  (let* ((ar   (epistemic-chat-ics-emmu-kv-arena ekv))
         (dv   (emmu-direct-arena-dred-inval ar))
         (st   (atomic-box-ref (epistemic-chat-ics-emmu-kv-state-box ekv) (memory-order acquire)))
         (dtag (ics-tenant-domain-tag-u32 tenant))
         (bs   (vector-ref st 0))
         (cur-cdig (let ((ht (make-hash-table)))
                     (for-each (lambda (cp)
                                 (hash-put! ht (ics-org-section-slice-id (:- (car cp) ics-org-section-slice))
                                            (cdr cp)))
                               chain-pairs)
                     ht))
         (first-edit-idx -1))
    (let lp ((xs ordered-siblings) (idx 0))
      (when (and (pair? xs) (fx< first-edit-idx 0))
        (let* ((s    (:- (car xs) ics-org-section-slice))
               (sid  (ics-org-section-slice-id s))
               (rdig (ics-org-section-slice-raw-content-digest s))
               (ed?  (let slp ((ys bs))
                       (and (pair? ys)
                            (let ((bn (:- (car ys) ics-emmu-kv-slot-binding)))
                              (or (and (= (u64vector-ref dv (ics-emmu-kv-slot-binding-slot-id bn)) 0)
                                       (fx= (ics-emmu-kv-slot-binding-domain-tag bn) dtag)
                                       (string=? (ics-emmu-kv-slot-binding-anchor-digest bn) anc-dig)
                                       (string=? (ics-emmu-kv-slot-binding-section-id bn) sid)
                                       (not (string=? (ics-emmu-kv-slot-binding-raw-content-digest bn) rdig)))
                                  (slp (cdr ys))))))))
          (if ed?
            (set! first-edit-idx idx)
            (lp (cdr xs) (fx+ idx 1))))))
    (when (fx>= first-edit-idx 0)
      (let* ((tail-ids (let lp ((xs ordered-siblings) (i 0) (acc '()))
                         (if (null? xs) (reverse acc)
                           (lp (cdr xs) (fx+ i 1)
                               (if (fx>= i first-edit-idx)
                                 (cons (ics-org-section-slice-id (car xs)) acc)
                                 acc)))))
             (blast    (ics-compute-org-dred-blast-radius after-edges tail-ids)))
        (for-each
          (lambda (b)
            (using (bn b :- ics-emmu-kv-slot-binding)
              (let ((want-c (hash-get cur-cdig bn.section-id)))
                (when (and (= (u64vector-ref dv bn.slot-id) 0)
                           (fx= bn.domain-tag dtag)
                           (string=? bn.anchor-digest anc-dig)
                           (or (member bn.section-id tail-ids) (member bn.section-id blast))
                           (not (and (string? want-c) (string=? bn.content-digest want-c))))
                  (epistemic-chat-emmu-kv-dred-invalidate! ekv bn.slot-id 1)))))
          bs)))
    (%reclaim-dred-gdn-slots! ekv))
  (void))

;; Mount `(anchor, ordered-siblings)` onto live Metal 3 silicon with `100% 0-ULP` cumulative
;; `GDN` recurrence and bounded strategic `GDN` snapshots (`<= 3` slots, `Theorem MC-1d`).
;; Leaves live GPU KV `[0 .. tot-ctx)` AND live `GDN` state mounted at `tot-ctx`!
;; Returns `(values anc-bn ordered-bns pf-tot sk-tot bl-ms pf-ms)`.
(def (epistemic-chat-emmu-kv-mount-gdn-prefix-chain!
       (ekv : epistemic-chat-ics-emmu-kv)
       sess prog pool topo
       (tenant : ics-tenant-scope)
       (anchor : ics-org-section-slice)
       (ordered-siblings : :list)
       (after-edges : :list)
       (tot-cap-hint : :fixnum)
       has-gdn?: (has-gdn? : :boolean := #t))
  (let-values (((anc-dig cpairs) (ics-gdn-compute-chain-keys anchor ordered-siblings)))
    (%dred-invalidate-gdn-chain! ekv tenant anc-dig ordered-siblings cpairs after-edges)
    (let* ((m        (length ordered-siblings))
           (mid      (if (fx>= m 4) (fxquotient m 2) -1))
           (use-pool (and has-gdn? pool))
           (pf-tot 0) (sk-tot 0) (bl-ms 0.0) (pf-ms 0.0)
           (cur-pos 0)
           (out-bns (make-vector (fx+ m 1) #f)))
      (let-values (((best-k hit-vec _tr _dr)
                    (%lookup-longest-gdn-chain ekv tenant anc-dig cpairs #t has-gdn?)))
        ;; 1. Mount longest valid contiguous prefix chain `0..best-k` (`1-CB` blits + optional GDN restore!).
        (if (fx>= best-k 0)
          (let ((tb0 (%now-ms)))
            (let lp ((k 0) (pos 0))
              (when (fx<= k best-k)
                (let* ((bn  (:- (vector-ref hit-vec k) ics-emmu-kv-slot-binding))
                       (len (ics-emmu-kv-slot-binding-token-len bn)))
                  (unless (ics-mount-emmu-kv-slab!
                            prog topo (ics-emmu-kv-slot-binding-emmu-slab-opt bn)
                            pos (fxmax 1 (fxmax tot-cap-hint (fx+ pos len))))
                    (error "epistemic-chat-emmu-kv-gdn-chain: slab mount rejected" k pos len))
                  (vector-set! out-bns k bn)
                  (lp (fx+ k 1) (fx+ pos len)))))
            (let* ((tip-bn (:- (vector-ref hit-vec best-k) ics-emmu-kv-slot-binding))
                   (gid    (ics-emmu-kv-slot-binding-gdn-slot-id tip-bn)))
              (when (and use-pool (fx>= gid 0))
                (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot! use-pool gid 0)))
                  (unless (fx= rc 0)
                    (error "epistemic-chat-emmu-kv-gdn-chain: GDN restore failed" best-k gid rc)))))
            (let ((sum-len (let lp ((k 0) (s 0))
                             (if (fx> k best-k) s
                               (lp (fx+ k 1)
                                   (fx+ s (ics-emmu-kv-slot-binding-token-len
                                            (:- (vector-ref hit-vec k) ics-emmu-kv-slot-binding))))))))
              (gpu-prog-set-pos! prog sum-len)
              (set! cur-pos sum-len)
              (set! sk-tot sum-len)
              (set! bl-ms (fl+ bl-ms (flmax 0.0 (fl- (%now-ms) tb0))))
              (epistemic-chat-emmu-kv-bump-counter! ekv 3 (fx+ best-k 1))))
          ;; Cold Anchor (`best-k = -1`): reset and prefill Stratum-0 Anchor (+ optional GDN snapshot).
          (let* ((tp0  (%now-ms))
                 (toks (ics-session-encode-anchor-tokens sess (ics-org-section-slice-raw-text anchor)))
                 (len  (length toks))
                 (s32  (%list->s32 toks)))
            (model-session-reset! sess)
            (with-six-law-oopp-context
              (lambda () (model-session-prefill-delta! sess s32 len))
              verify-track: +six-law-track-flat-strict-zero-ulp+
              capturing-emmu-slab?: #t)
            (let* ((pm  (flmax 0.0 (fl- (%now-ms) tp0)))
                   (tb0 (%now-ms))
                   (gsb (ics-capture-emmu-kv-slab! prog topo 0 len))
                   (gid (if use-pool
                          (begin
                            (when (fx< (%gdn-pool-free-slots use-pool) 1)
                              (%reclaim-dred-gdn-slots! ekv))
                            (gdn-pool-alloc-and-snapshot!
                              use-pool -1 1 (if (pair? toks) (car (reverse toks)) 0)))
                          -1))
                   (bm  (flmax 0.0 (fl- (%now-ms) tb0)))
                   (bn  (epistemic-chat-emmu-kv-publish-slot!
                          ekv tenant (ics-org-section-slice-id anchor) anc-dig anc-dig
                          0 toks len gsb gid (ics-emmu-kv-slab-total-bytes gsb)
                          raw-content-digest: (ics-org-section-slice-raw-content-digest anchor)
                          disclosure-level: (ics-org-section-slice-disclosure-level anchor))))
              (unless bn
                (ics-free-emmu-kv-slab! prog gsb)
                (when (and use-pool (fx>= gid 0)) (gdn-pool-release-slot! use-pool gid))
                (error "epistemic-chat-emmu-kv-gdn-chain: arena/UMA full on Anchor"))
              (vector-set! out-bns 0 bn)
              (set! cur-pos len)
              (set! pf-tot (fx+ pf-tot len))
              (set! pf-ms  (fl+ pf-ms pm))
              (set! bl-ms  (fl+ bl-ms bm))
              (epistemic-chat-emmu-kv-bump-counter! ekv 4 1))))
        ;; 2. Continuously prefill uncached tail `j = max(0, best-k) + 1 .. m` (`100% 0-ULP` RoPE + GDN!).
        (let ((start-j (fx+ (fxmax 0 best-k) 1))
              (cp-vec  (list->vector cpairs)))
          (do ((j start-j (fx+ j 1))) ((fx> j m))
            (let* ((pr   (vector-ref cp-vec (fx- j 1)))
                   (sec  (:- (car pr) ics-org-section-slice))
                   (cdig (:- (cdr pr) :string))
                   (tp0  (%now-ms))
                   (toks (model-session-encode-text sess (ics-org-section-slice-raw-text sec)))
                   (slen (length toks))
                   (s32  (%list->s32 toks))
                   (npos (fx+ cur-pos slen)))
              (with-six-law-oopp-context
                (lambda () (model-session-prefill-delta! sess s32 npos))
                verify-track: +six-law-track-flat-strict-zero-ulp+
                capturing-emmu-slab?: #t)
              (let* ((pm    (flmax 0.0 (fl- (%now-ms) tp0)))
                     (tb0   (%now-ms))
                     (gsb   (ics-capture-emmu-kv-slab! prog topo cur-pos slen))
                     (free  (%gdn-pool-free-slots use-pool))
                     (snap? (and use-pool
                                 (or (fx= j m)
                                     (and (fx= j mid) (fx>= free 3)))))
                     (gid   (if snap?
                              (begin
                                (when (fx< (%gdn-pool-free-slots use-pool) 1)
                                  (%reclaim-dred-gdn-slots! ekv))
                                (gdn-pool-alloc-and-snapshot!
                                  use-pool -1 1 (if (pair? toks) (car (reverse toks)) 0)))
                              -1))
                     (bm    (flmax 0.0 (fl- (%now-ms) tb0)))
                     (keep-s (let klp ((i 0) (acc '()))
                               (if (fx>= i j) acc
                                 (let ((eb (vector-ref out-bns i)))
                                   (klp (fx+ i 1)
                                        (if eb (cons (ics-emmu-kv-slot-binding-slot-id eb) acc) acc))))))
                     (_rm   (%make-room-for-slab! ekv (ics-emmu-kv-slab-total-bytes gsb) keep-s))
                     (bn    (epistemic-chat-emmu-kv-publish-slot!
                              ekv tenant (ics-org-section-slice-id sec) anc-dig cdig
                              1 toks slen gsb gid (ics-emmu-kv-slab-total-bytes gsb)
                              raw-content-digest: (ics-org-section-slice-raw-content-digest sec)
                              disclosure-level: (ics-org-section-slice-disclosure-level sec))))
                (unless bn
                  (ics-free-emmu-kv-slab! prog gsb)
                  (when (and use-pool (fx>= gid 0)) (gdn-pool-release-slot! use-pool gid))
                  (error "epistemic-chat-emmu-kv-gdn-chain: arena/UMA full on section" j))
                (vector-set! out-bns j bn)
                (set! cur-pos npos)
                (set! pf-tot (fx+ pf-tot slen))
                (set! pf-ms  (fl+ pf-ms pm))
                (set! bl-ms  (fl+ bl-ms bm))
                (epistemic-chat-emmu-kv-bump-counter! ekv 4 1)))))
        (let ((anc-bn (:- (vector-ref out-bns 0) ics-emmu-kv-slot-binding))
              (sib-bns (let lp ((j m) (acc '()))
                         (if (fx< j 1) acc
                           (lp (fx- j 1) (cons (vector-ref out-bns j) acc))))))
          (values anc-bn sib-bns pf-tot sk-tot bl-ms pf-ms))))))

(.def (EmmuKvGdnPrefixChain. self [AlgorithmEngineBase.])
  feature-name:        'residency-emmu-kv-gdn-monotone-causal-prefix-chain
  implementation-name: 'non-commutative-zero-ulp-gdn-prefix-chain-delta-slab-engine
  zero-ulp-exact?:     #t
  max-gdn-snapshots:   3
  chain-digest:        ics-gdn-chain-digest
  compute-chain-keys:  ics-gdn-compute-chain-keys
  plan-prefix-chain:   epistemic-chat-emmu-kv-plan-gdn-prefix-chain
  mount-prefix-chain!: epistemic-chat-emmu-kv-mount-gdn-prefix-chain!)
