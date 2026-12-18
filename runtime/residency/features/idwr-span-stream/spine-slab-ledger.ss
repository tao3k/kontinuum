;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/spine-slab-ledger
;;;
;;; Constitutional Law 26/27/28 (`RC-1a..1d`, `TC-1a`, `SAC-22..32`) Live
;;; GPU-Zero Host-RAM Stratum-Spine EMUU-KV Slab Ledger for IDWR Serving:
;;;   - Projects stateless OpenAI `/v1/chat/completions` linear spines onto
;;;     Kontinuum's Host-RAM `"EMKV2"` KV + `24x GDN` slab architecture (`0 B`
;;;     persistent GPU overhead),
;;;   - Holds strictly bounded (`<= max-branches`) Host-RAM spine & stratum-boundary
;;;     metadata and bounded (`<= 256 MiB`) Host-RAM `"EMKV2"` slabs,
;;;   - Enforces strict fail-closed `(slot-id, epoch)` + Law 28 `0`-byte drift
;;;     hardware-topology fence (`cross-scope-hits == 0`, `slab-drift-rejects == 0`),
;;;   - Preserves conversational stratum boundaries across `M-Cone` turns and
;;;     multi-branch topic switches, projecting surviving boundaries into
;;;     attached `CertifiedSuper32` hardware `anchor_mask` (`0` GPU waves,
;;;     `0` tape invalidations).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO raw boxes.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 spine-ledger-branch-lookup-admissible?
                 spine-slab-spill-admissible?
                 spine-slab-restore-admissible?
                 spine-slab-topology-certify-zero-drift?
                 spine-slab-topology-fingerprint-match?
                 spine-slab-mt-anchor-spill-admissible?
                 stratum-turn-boundaries-admissible?
                 stratum-turn-boundary-offset-valid?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ics-kv-clean-spill-prefix-len
                 ics-stratum-boundary-retokenize-needed?)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ChatIcsKvMemorySpec.)
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-parse-turns-wire
                 model-session-encode-chat-tokens)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-oopp-compacted?
                 gpu-prog-restore-oopp-cursors!)
        (only-in :tao3k/kontinuum/runtime/wavefront/gdn-lineage-pool
                 gdn-pool-restore-slot-async!)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
                 ics-discover-gpu-topology
                 ics-gpu-topology-attn-layers
                 ics-gpu-topology-has-gdn-layers?
                 ics-gpu-topology-swa-window
                 ics-gpu-attn-layer-info)
        (only-in "../../epistemic-emmu-kv-slab-codec.ss"
                 emkv-cpu-topology-spec-recur-sizes
                 ics-capture-emkv-cpu-topology-spec
                 ics-emmu-kv-checkpoint-admissible?
                 ics-layer-checkpoint-span
                 ics-physical-emmu-kv-bundle-byte-size
                 ics-capture-physical-emmu-kv-bundle!
                 ics-free-physical-emmu-kv-bundle!
                 ics-encode-physical-emmu-kv-bundle
                 ics-direct-live-mount-emkv2-transient!)
        "../idwr-natural-fork/natural-fork.ss")

(export
  (struct-out spine-branch-entry)
  (struct-out spine-slab-entry)
  (struct-out slot-spine-slab-ledger)
  create-slot-spine-slab-ledger
  slot-spine-slab-ledger-clear!
  slot-spine-slab-ledger-record-and-project!
  slot-spine-slab-ledger-sync-anchors!
  slot-spine-slab-ledger-maybe-spill-live!
  slot-spine-slab-ledger-maybe-spill-branch!
  slot-spine-slab-ledger-try-restore-slab!
  slot-spine-slab-ledger-stats)

(def +spine-ledger-max-prefix-toks+      2048)
(def (%spine-slab-max-host-bytes) => :fixnum
  (fx* (:- (.@ ChatIcsKvMemorySpec. max-slab-host-pool-mib) :fixnum) 1048576))
(def (%spine-slab-max-single-bytes) => :fixnum
  (fx* (:- (.@ ChatIcsKvMemorySpec. max-single-slab-mib) :fixnum) 1048576))
(def +spine-slab-min-tokens+             96)
(def +spine-slab-min-restore-tokens+     64)
(def +spine-slab-min-divergence+         32)

(defstruct spine-branch-entry
  ((slot-id      : :fixnum)
   (epoch        : :fixnum)
   (toks         : :list)
   (boundaries   : :list)
   (last-use-seq : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#spine-branch-entry)

(defstruct spine-slab-entry
  ((slot-id      : :fixnum)
   (epoch        : :fixnum)
   (toks         : :list)
   (slab-len     : :fixnum)
   (rewindable?  : :boolean)
   (topo-ng      : :fixnum)
   (topo-ns      : :fixnum)
   (topo-rec-b   : :integer)
   (topo-gbpt    : :integer)
   (topo-sbpt    : :integer)
   (raw-u8       : :u8vector)
   (byte-size    : :integer)
   (last-use-seq : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#spine-slab-entry)

(defstruct slot-spine-slab-ledger
  ((max-branches          : :fixnum)
   (seq                   : :fixnum)
   (branches              : :list)
   (max-slab-host-bytes   : :integer)
   (slabs                 : :list)
   (slab-host-bytes       : :integer)
   lcp-hits-b
   cross-scope-rejects-b
   cross-scope-hits-b
   evictions-b
   anchors-pinned-b
   slab-spills-b
   slab-restores-b
   slab-tokens-saved-b
   slab-evictions-b
   slab-faults-b
   slab-zero-drift-cert-b
   slab-drift-rejects-b
   stratum-bnds-proj-b)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#slot-spine-slab-ledger)

(def (create-slot-spine-slab-ledger
       (max-branches : :fixnum := 16)
       (max-slab-host-bytes : :integer := (%spine-slab-max-host-bytes)))
  => slot-spine-slab-ledger
  (make-slot-spine-slab-ledger
    (fxmax 1 max-branches) 0 '()
    (max 0 max-slab-host-bytes) '() 0
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (%take-bounded (xs : :list) (lim : :fixnum)) => :list
  (let lp ((r xs) (k lim) (acc '()))
    (if (or (fx<= k 0) (null? r))
      (reverse acc)
      (lp (cdr r) (fx- k 1) (cons (car r) acc)))))

(def (%list-lcp (a : :list) (b : :list)) => :fixnum
  (let lp ((xs a) (ys b) (k 0 :- :fixnum)) => :fixnum
    (if (or (null? xs) (null? ys))
      k
      (if (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum))
        (lp (cdr xs) (cdr ys) (fx+ k 1))
        k))))

(def (%merge-boundaries (a : :list) (b : :list) (lim : :fixnum)) => :list
  (def (ins (x : :fixnum) (xs : :list)) => :list
    (cond
      ((null? xs) (list x))
      ((fx< x (:- (car xs) :fixnum)) (cons x xs))
      ((fx= x (:- (car xs) :fixnum)) xs)
      (else (cons (car xs) (ins x (cdr xs))))))
  (let lp ((xs (append a b)) (acc '()))
    (if (null? xs)
      acc
      (let ((v (car xs)))
        (lp (cdr xs)
            (if (and (fixnum? v) (fx> (:- v :fixnum) 0) (fx< (:- v :fixnum) lim))
              (ins (:- v :fixnum) acc)
              acc))))))

(def (%evict-lru-branch (xs : :list)) => :list
  (if (null? xs)
    '()
    (let* ((min-e (let lp ((r (cdr xs)) (best (car xs)))
                    (if (null? r)
                      best
                      (let ((cur (car r)))
                        (lp (cdr r)
                            (if (fx< (spine-branch-entry-last-use-seq cur)
                                     (spine-branch-entry-last-use-seq best))
                              cur
                              best)))))))
      (let rm ((r xs) (acc '()) (dropped? #f))
        (if (null? r)
          (reverse acc)
          (if (and (not dropped?) (eq? (car r) min-e))
            (rm (cdr r) acc #t)
            (rm (cdr r) (cons (car r) acc) dropped?)))))))

(def (slot-spine-slab-ledger-clear! ledger) => :fixnum
  (if (not (slot-spine-slab-ledger? ledger))
    0
    (using (lg ledger :- slot-spine-slab-ledger)
      (let ((n  (length lg.branches))
            (ns (length lg.slabs)))
        (when (fx> n 0)
          (set! lg.branches '())
          (atomic-fxbox-fetch-add! lg.evictions-b n (memory-order acquire-release)))
        (when (fx> ns 0)
          (set! lg.slabs '())
          (set! lg.slab-host-bytes 0)
          (atomic-fxbox-fetch-add! lg.slab-evictions-b ns (memory-order acquire-release)))
        n))))

;; Record current turn's prompt prefix & stratum boundaries in Host-RAM (`0 B` GPU),
;; finding the longest same-`(slot, epoch)` prefix match under Law 26 `SAC-25`.
;; Returns `(values merged-boundaries best-lcp)`.
(def (slot-spine-slab-ledger-record-and-project!
       (ledger : slot-spine-slab-ledger)
       (req-slot : :fixnum) (live-slot : :fixnum)
       (req-epoch : :fixnum) (live-epoch : :fixnum)
       (prompt-toks : :list) (extra-boundaries : :list)
       (saved-toks : :fixnum) (total-toks : :fixnum)
       (evict-pending? : :boolean))
  (using (lg ledger :- slot-spine-slab-ledger)
    (let* ((pfx     (%take-bounded prompt-toks +spine-ledger-max-prefix-toks+))
           (cur-len (length lg.branches))
           (best-e  #f)
           (best-l  0))
      (when (pair? pfx)
        (for-each
          (lambda (e)
            (let ((lcp (%list-lcp (spine-branch-entry-toks e) pfx)))
              (when (fx> lcp 0)
                (let ((esl (spine-branch-entry-slot-id e))
                      (eep (spine-branch-entry-epoch e)))
                  (if (spine-ledger-branch-lookup-admissible?
                        req-slot esl req-epoch eep lcp total-toks evict-pending?
                        lg.max-branches cur-len)
                    (when (fx> lcp best-l)
                      (set! best-l lcp)
                      (set! best-e e))
                    (when (or (not (fx= req-slot esl)) (not (fx= req-epoch eep)))
                      (atomic-fxbox-fetch-add! lg.cross-scope-rejects-b 1 (memory-order acquire-release))))))))
          lg.branches))
      (when (fx> best-l 0)
        (atomic-fxbox-fetch-add! lg.lcp-hits-b 1 (memory-order acquire-release)))
      (let* ((inherited (if best-e (spine-branch-entry-boundaries best-e) '()))
             (bnds      (%merge-boundaries extra-boundaries
                                           (if (fx> saved-toks 0) (cons saved-toks inherited) inherited)
                                           total-toks)))
        (when (and (not evict-pending?) (fx> req-slot 0) (fx= req-slot live-slot)
                   (fx>= req-epoch 0) (fx= req-epoch live-epoch) (pair? pfx))
          (set! lg.seq (fx+ lg.seq 1))
          (let ((new-e (make-spine-branch-entry req-slot req-epoch pfx bnds lg.seq)))
            (if (and best-e (fx= best-l (length (spine-branch-entry-toks best-e))))
              ;; Monotonic extension of the same branch: replace in place (0 extra slots).
              (set! lg.branches
                    (cons new-e (let rm ((r lg.branches) (acc '()))
                                  (if (null? r) (reverse acc)
                                    (if (eq? (car r) best-e)
                                      (rm (cdr r) acc)
                                      (rm (cdr r) (cons (car r) acc)))))))
              (begin
                (when (fx>= (length lg.branches) lg.max-branches)
                  (set! lg.branches (%evict-lru-branch lg.branches))
                  (atomic-fxbox-fetch-add! lg.evictions-b 1 (memory-order acquire-release)))
                (set! lg.branches (cons new-e lg.branches))))))
        (values bnds (fxmax saved-toks best-l))))))

;; Law 25/26 (`SAC-42`/`SAC-43`): Extract exact interior stratum-turn token
;; boundaries from compiled `turns-wire` (non-prefix `context_graph` C4 MRO
;; cones, C4 `agent_shield` 4-stratum prompts, and multi-turn spines) via
;; cumulative-turn prefix LCP against `prompt-toks` (`0` GPU waves, `0` hardcoded
;; template offsets, strictly bounded by `max-anchors`).
(def (%extract-stratum-turn-boundaries
       (lg : slot-spine-slab-ledger) rt-opt (turns-str : :string) (think? : :boolean)
       (prompt-toks : :list) (saved-toks : :fixnum) (total-toks : :fixnum) (max-anchors : :fixnum)) => :list
  (if (or (not rt-opt) (not (string? turns-str)) (fx<= (string-length turns-str) 0) (null? prompt-toks)
          (fx> saved-toks 0))
    '()
    (with-catch
      (lambda (e) (%slab-record-fault! lg "stratum-boundaries" e) '())
      (lambda ()
        (let* ((turns    (mg-parse-turns-wire turns-str))
               (nt       (if (list? turns) (length turns) 0))
               (max-cold (:- (.@ ChatIcsKvMemorySpec. max-cold-anchor-turns) :fixnum)))
          (if (or (not (ics-stratum-boundary-retokenize-needed? saved-toks nt max-cold))
                  (not (stratum-turn-boundaries-admissible? nt total-toks max-anchors)))
            '()
            (let ((p1 (string (integer->char 1)))
                  (p2 (string (integer->char 2))))
              (let lp ((xs turns) (rem (fx- nt 1)) (wire "") (prev 0) (cnt 0) (acc '()))
                (if (or (fx<= rem 0) (null? xs) (fx>= cnt max-anchors))
                  (reverse acc)
                  (let* ((t     (car xs))
                         (role  (if (and (pair? t) (string? (car t))) (:- (car t) :string) "user"))
                         (body  (if (and (pair? t) (string? (cdr t))) (:- (cdr t) :string) ""))
                         (nwire (string-append wire p1 role p2 body))
                         (ptoks (model-session-encode-chat-tokens rt-opt nwire think?))
                         (off   (if (list? ptoks) (%list-lcp ptoks prompt-toks) 0)))
                    (if (stratum-turn-boundary-offset-valid? off prev total-toks cnt max-anchors)
                      (lp (cdr xs) (fx- rem 1) nwire off (fx+ cnt 1) (cons off acc))
                      (lp (cdr xs) (fx- rem 1) nwire prev cnt acc))))))))))))

(def (slot-spine-slab-ledger-sync-anchors!
       ledger c4-opt
       (req-slot : :fixnum) (live-slot : :fixnum)
       (req-epoch : :fixnum) (live-epoch : :fixnum)
       (prompt-toks : :list) (extra-boundaries : :list)
       (saved-toks : :fixnum) (total-toks : :fixnum)
       (evict-pending? : :boolean)
       (max-anchors : :fixnum := 16)
       rt-opt: (rt-opt #f)
       turns-str: (turns-str : :string := "")
       think?: (think? : :boolean := #f)) => :fixnum
  (if (not (slot-spine-slab-ledger? ledger))
    (slot-natural-fork-sync-stratum-anchors!
      c4-opt extra-boundaries saved-toks total-toks max-anchors
      req-slot: req-slot live-slot: live-slot
      req-epoch: req-epoch live-epoch: live-epoch
      evict-pending?: evict-pending?)
    (let* ((turn-bnds (%extract-stratum-turn-boundaries
                        ledger rt-opt turns-str think? prompt-toks saved-toks total-toks max-anchors))
           (all-extra (if (pair? turn-bnds) (append extra-boundaries turn-bnds) extra-boundaries)))
      (when (pair? turn-bnds)
        (atomic-fxbox-fetch-add! (slot-spine-slab-ledger-stratum-bnds-proj-b ledger)
                                 (length turn-bnds) (memory-order acquire-release)))
      (let-values (((bnds _lcp)
                    (slot-spine-slab-ledger-record-and-project!
                      ledger req-slot live-slot req-epoch live-epoch
                      prompt-toks all-extra saved-toks total-toks evict-pending?)))
        (let ((pinned (slot-natural-fork-sync-stratum-anchors!
                        c4-opt bnds saved-toks total-toks max-anchors
                        req-slot: req-slot live-slot: live-slot
                        req-epoch: req-epoch live-epoch: live-epoch
                        evict-pending?: evict-pending?)))
          (atomic-fxbox-set! (slot-spine-slab-ledger-anchors-pinned-b ledger)
                             pinned (memory-order release))
          pinned)))))

(def (%slab-record-fault! (lg : slot-spine-slab-ledger) (label : :string) err) => :void
  (atomic-fxbox-fetch-add! (slot-spine-slab-ledger-slab-faults-b lg) 1 (memory-order acquire-release))
  (display (string-append "[slot-spine-slab-ledger] " label " fault: ") (host-console-error-port))
  (display-exception err (host-console-error-port))
  (void))

(def (%topo-origin-rewindable? topo (tok-len : :fixnum)) => :boolean
  (if (ics-gpu-topology-has-gdn-layers? topo)
    #f
    (%topo-kv-prefix-intact? topo tok-len)))

;; True iff every attention layer's checkpoint span at `tok-len` starts at origin `0`
;; (all Global layers `swa-win == 0`, plus any SWA layer not yet wrapped `tok-len <= swa-win + 1`).
(def (%topo-kv-prefix-intact? topo (tok-len : :fixnum)) => :boolean
  (let* ((layers (ics-gpu-topology-attn-layers topo))
         (nl     (vector-length layers)))
    (let lp ((i 0))
      (if (fx>= i nl)
        #t
        (let-values (((sp-st _sp-len) (ics-layer-checkpoint-span (vector-ref layers i) tok-len)))
          (if (fx= sp-st 0)
            (lp (fx+ i 1))
            #f))))))

;; Law 28 (`TC-1a`, `SAC-31`): Compute exact hardware-topology fingerprint
;; `(values ng ns rec-b gbpt sbpt exact-bytes)` directly from live `prog` + `topo`
;; (`0` hardcoded head counts).
(def (%topo-live-kv-summary prog topo (tok-len : :fixnum))
  (let* ((spec   (ics-capture-emkv-cpu-topology-spec prog topo))
         (layers (ics-gpu-topology-attn-layers topo))
         (nl     (vector-length layers))
         (seen   (make-hash-table))
         (ng     0)
         (ns     0)
         (gbpt   0)
         (sbpt   0)
         (kv-b   0)
         (rec-b  0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nl))
      (using (ly (vector-ref layers i) :- ics-gpu-attn-layer-info)
        (unless (hash-key? seen ly.k-bid)
          (hash-put! seen ly.k-bid #t)
          (let* ((dt-b (if (eq? ly.dtype 'f16) 2 4))
                 (bpt  (* 2 ly.h-kv ly.head-dim dt-b)))
            (if (fx<= ly.swa-win 0)
              (begin
                (set! ng (fx+ ng 1))
                (set! gbpt (+ gbpt bpt))
                (set! kv-b (+ kv-b (* bpt tok-len))))
              (begin
                (set! ns (fx+ ns 1))
                (set! sbpt (+ sbpt bpt))
                (set! kv-b (+ kv-b (* bpt (min tok-len (fx+ ly.swa-win 1)))))))))))
    (for-each
      (lambda (rs) (set! rec-b (+ rec-b (:- (vector-ref rs 2) :fixnum))))
      (emkv-cpu-topology-spec-recur-sizes spec))
    (values ng ns rec-b gbpt sbpt (+ kv-b rec-b))))

(def (%list-prefix-exact? (pfx : :list) (full : :list)) => :boolean
  (let lp ((a pfx) (b full))
    (cond
      ((null? a) #t)
      ((null? b) #f)
      ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (lp (cdr a) (cdr b)))
      (else #f))))

(def (%evict-lru-slab! (lg : slot-spine-slab-ledger)) => :boolean
  (using (l lg :- slot-spine-slab-ledger)
    (if (null? l.slabs)
      #f
      (let* ((victim (let lp ((r (cdr l.slabs)) (best (car l.slabs)))
                       (if (null? r)
                         best
                         (let ((cur (car r)))
                           (lp (cdr r)
                               (if (fx< (spine-slab-entry-last-use-seq cur)
                                        (spine-slab-entry-last-use-seq best))
                                 cur
                                 best))))))
             (vbytes (spine-slab-entry-byte-size victim)))
        (set! l.slabs
              (let rm ((r l.slabs) (acc '()) (dropped? #f))
                (if (null? r)
                  (reverse acc)
                  (if (and (not dropped?) (eq? (car r) victim))
                    (rm (cdr r) acc #t)
                    (rm (cdr r) (cons (car r) acc) dropped?)))))
        (set! l.slab-host-bytes (max 0 (- l.slab-host-bytes vbytes)))
        (atomic-fxbox-fetch-add! l.slab-evictions-b 1 (memory-order acquire-release))
        #t))))

(def (%find-identical-slab (slabs : :list) (slot-id : :fixnum) (epoch : :fixnum)
                           (toks : :list) (tok-len : :fixnum))
  (let lp ((r slabs))
    (if (null? r)
      #f
      (let ((e (:- (car r) spine-slab-entry)))
        (if (and (fx= (spine-slab-entry-slot-id e) slot-id)
                 (fx= (spine-slab-entry-epoch e) epoch)
                 (fx= (spine-slab-entry-slab-len e) tok-len)
                 (fx= (%list-lcp (spine-slab-entry-toks e) toks) tok-len))
          e
          (lp (cdr r)))))))

;; Law 26/27 (`SAC-28a`): Spill live GPU KV + GDN recurrent state into ONE bounded Host-RAM
;; `"EMKV2"` `u8vector` (`0 B` persistent GPU overhead) strictly on branch divergence
;; (`live-kv-len - live-lcp >= 32`) under nominal host pressure.
(def (slot-spine-slab-ledger-maybe-spill-live!
       ledger prog
       (req-slot : :fixnum) (live-slot : :fixnum) (epoch : :fixnum)
       (nominal? : :boolean) (live-ok? : :boolean) (evict-pending? : :boolean)
       (has-rec? : :boolean) (eph-tail : :fixnum)
       (live-toks : :list) (live-kv-len : :fixnum) (live-lcp : :fixnum)
       clean-pf-len: (clean-pf-len : :fixnum := 0)) => :boolean
  (if (or (not (slot-spine-slab-ledger? ledger))
          (not prog)
          (not (fx> req-slot 0))
          (not (fx= req-slot live-slot))
          (fx< epoch 0)
          (and has-rec? (not (fx= eph-tail 0)))
          (fx< live-kv-len +spine-slab-min-tokens+)
          (fx< (fx- live-kv-len live-lcp) +spine-slab-min-divergence+)
          (not (fx= (length live-toks) live-kv-len)))
    #f
    (using (lg ledger :- slot-spine-slab-ledger)
      (let* ((topo      (ics-discover-gpu-topology prog))
             (swa-win   (ics-gpu-topology-swa-window topo))
             (spill-len (if (fx> clean-pf-len 0)
                          (ics-kv-clean-spill-prefix-len
                            has-rec? live-kv-len clean-pf-len swa-win
                            +spine-slab-min-tokens+ live-lcp +spine-slab-min-divergence+)
                          live-kv-len))
             (spill-toks (if (fx< spill-len live-kv-len)
                           (%take-bounded live-toks spill-len)
                           live-toks))
             (dup (%find-identical-slab lg.slabs req-slot epoch spill-toks spill-len)))
        (if dup
          (begin
            (set! lg.seq (fx+ lg.seq 1))
            (set! (spine-slab-entry-last-use-seq dup) lg.seq)
            #t)
          (with-catch
            (lambda (e) (%slab-record-fault! lg "spill" e) #f)
            (lambda ()
              (let ((comp? (and (gpu-prog-oopp-compacted? prog) #t)))
                (if (not (ics-emmu-kv-checkpoint-admissible? topo spill-len))
                  #f
                  (let ((est-b (ics-physical-emmu-kv-bundle-byte-size prog topo spill-len)))
                    (let-values (((ng ns rec-b gbpt sbpt exact-b) (%topo-live-kv-summary prog topo spill-len)))
                      (if (not (spine-slab-topology-certify-zero-drift?
                                 exact-b est-b ng ns rec-b has-rec?))
                        (begin
                          (atomic-fxbox-fetch-add! lg.slab-drift-rejects-b 1 (memory-order acquire-release))
                          #f)
                        (if (not (spine-slab-spill-admissible?
                                   nominal? live-ok? comp? evict-pending? has-rec? eph-tail
                                   spill-len live-lcp est-b
                                   (%spine-slab-max-single-bytes) lg.max-slab-host-bytes
                                   +spine-slab-min-tokens+ +spine-slab-min-divergence+))
                          #f
                          (let ((bnd #f)
                                (raw #f))
                            (dynamic-wind
                              void
                              (lambda ()
                                (set! bnd (ics-capture-physical-emmu-kv-bundle! prog topo 0 spill-len))
                                (set! raw (ics-encode-physical-emmu-kv-bundle prog topo bnd spill-toks)))
                              (lambda ()
                                (when bnd (ics-free-physical-emmu-kv-bundle! prog bnd))))
                            (let ((rlen (if (u8vector? raw) (u8vector-length raw) 0)))
                              (if (or (<= rlen 0) (> rlen lg.max-slab-host-bytes))
                                #f
                                (begin
                                  (let ev ((guard 0))
                                    (when (and (fx< guard 64)
                                               (> (+ lg.slab-host-bytes rlen) lg.max-slab-host-bytes)
                                               (%evict-lru-slab! lg))
                                      (ev (fx+ guard 1))))
                                  (if (> (+ lg.slab-host-bytes rlen) lg.max-slab-host-bytes)
                                    #f
                                    (begin
                                      (set! lg.seq (fx+ lg.seq 1))
                                      (set! lg.slabs
                                            (cons (make-spine-slab-entry
                                                    req-slot epoch spill-toks spill-len
                                                    (%topo-origin-rewindable? topo spill-len)
                                                    ng ns rec-b gbpt sbpt
                                                    raw rlen lg.seq)
                                                  lg.slabs))
                                      (set! lg.slab-host-bytes (+ lg.slab-host-bytes rlen))
                                      (atomic-fxbox-fetch-add! lg.slab-spills-b 1 (memory-order acquire-release))
                                      (atomic-fxbox-fetch-add! lg.slab-zero-drift-cert-b 1 (memory-order acquire-release))
                                      #t)))))))))))))))))))

;; Spill either live KV (or clean pre-thinking SWA boundary `ICM-3b`) OR recurrent `mt-anchor`
;; into Host-RAM (`0 B` persistent GPU, 0-byte drift certified).
(def (slot-spine-slab-ledger-maybe-spill-branch!
       ledger prog pool
       (req-slot : :fixnum) (live-slot : :fixnum) (epoch : :fixnum)
       (nominal? : :boolean) (live-ok? : :boolean) (evict-pending? : :boolean)
       (has-rec? : :boolean) (eph-tail : :fixnum)
       (live-toks : :list) (live-kv-len : :fixnum) (live-lcp : :fixnum)
       (mt-slot-id : :fixnum) (mt-slot-epoch : :fixnum) (mt-pf-toks : :list)
       (pids : :list) (best-live-reuse : :fixnum)
       clean-pf-len: (clean-pf-len : :fixnum := 0)) => :boolean
  (if (or (not has-rec?) (fx= eph-tail 0))
    (slot-spine-slab-ledger-maybe-spill-live!
      ledger prog req-slot live-slot epoch
      nominal? live-ok? evict-pending? has-rec? eph-tail
      live-toks live-kv-len live-lcp clean-pf-len: clean-pf-len)
    (let ((mt-len (length mt-pf-toks)))
      (if (or (not (slot-spine-slab-ledger? ledger)) (not prog) (not pool)
              (not (fx> req-slot 0)) (not (fx= req-slot live-slot)) (fx< epoch 0)
              (not (fx>= mt-slot-id 0)) (not (fx= best-live-reuse 0))
              (fx< mt-len +spine-slab-min-tokens+) (fx> mt-len live-kv-len))
        #f
        (using (lg ledger :- slot-spine-slab-ledger)
          (let ((dup (%find-identical-slab lg.slabs req-slot epoch mt-pf-toks mt-len)))
            (if dup
              (begin
                (set! lg.seq (fx+ lg.seq 1))
                (set! (spine-slab-entry-last-use-seq dup) lg.seq)
                #t)
              (with-catch
                (lambda (e) (%slab-record-fault! lg "mt-anchor-spill" e) #f)
                (lambda ()
                  (let* ((comp?   (and (gpu-prog-oopp-compacted? prog) #t))
                         (topo    (ics-discover-gpu-topology prog))
                         (mt-lcp  (%list-lcp mt-pf-toks pids))
                         (pfx-ok? (%list-prefix-exact? mt-pf-toks live-toks))
                         (kv-ok?  (%topo-kv-prefix-intact? topo live-kv-len))
                         (est-b   (if (ics-emmu-kv-checkpoint-admissible? topo mt-len)
                                    (ics-physical-emmu-kv-bundle-byte-size prog topo mt-len)
                                    0)))
                    (if (not (spine-slab-mt-anchor-spill-admissible?
                               nominal? live-ok? comp? evict-pending? has-rec? eph-tail
                               (fx>= mt-slot-id 0) best-live-reuse pfx-ok? kv-ok?
                               mt-len live-kv-len mt-lcp est-b
                               (%spine-slab-max-single-bytes) lg.max-slab-host-bytes
                               +spine-slab-min-tokens+ +spine-slab-min-divergence+))
                      #f
                      (let-values (((rc _rp _re _rt)
                                    (gdn-pool-restore-slot-async! pool mt-slot-id 0 mt-slot-epoch)))
                        (if (not (fx= (:- rc :fixnum) 0))
                          #f
                          (slot-spine-slab-ledger-maybe-spill-live!
                            ledger prog req-slot live-slot epoch
                            nominal? #t evict-pending? #t 0
                            mt-pf-toks mt-len mt-lcp))))))))))))))

;; Law 26/27 (`SAC-28b`): Direct-to-Live 1-CB Zero-Duplicate-Snapshot restore from bounded
;; Host-RAM `"EMKV2"` slab (`0 B` persistent GPU overhead) when strictly beating live reuse.
;; Returns restored prefix token count `k > 0`, or `0` fail-closed.
(def (slot-spine-slab-ledger-try-restore-slab!
       ledger prog
       (req-slot : :fixnum) (epoch : :fixnum) (evict-pending? : :boolean)
       (pids : :list) (n-pids : :fixnum) (live-reuse-len : :fixnum)
       (has-rec? : :boolean)) => :fixnum
  (if (or (not (slot-spine-slab-ledger? ledger)) (not prog) (null? pids) (fx<= n-pids 1))
    0
    (using (lg ledger :- slot-spine-slab-ledger)
      (if (null? lg.slabs)
        0
        (let ((best-e #f)
              (best-k 0))
          (for-each
            (lambda (e)
              (let* ((se   (:- e spine-slab-entry))
                     (slen (spine-slab-entry-slab-len se))
                     (lcp  (fxmin (fx- n-pids 1)
                                  (fxmin slen (%list-lcp (spine-slab-entry-toks se) pids)))))
                (when (fx> lcp 0)
                  (let ((esl (spine-slab-entry-slot-id se))
                        (eep (spine-slab-entry-epoch se)))
                    (if (spine-slab-restore-admissible?
                          req-slot esl epoch eep evict-pending?
                          has-rec? (spine-slab-entry-rewindable? se)
                          slen lcp live-reuse-len n-pids +spine-slab-min-restore-tokens+)
                      (when (fx> lcp best-k)
                        (set! best-k lcp)
                        (set! best-e se))
                      (when (or (not (fx= req-slot esl)) (not (fx= epoch eep)))
                        (atomic-fxbox-fetch-add! lg.cross-scope-rejects-b 1 (memory-order acquire-release))))))))
            lg.slabs)
          (if (or (not best-e) (fx<= best-k 0))
            0
            (with-catch
              (lambda (e) (%slab-record-fault! lg "restore" e) 0)
              (lambda ()
                (let* ((topo  (ics-discover-gpu-topology prog))
                       (raw   (spine-slab-entry-raw-u8 best-e))
                       (stoks (spine-slab-entry-toks best-e)))
                  (let-values (((lng lns lrec lgbpt lsbpt _exb) (%topo-live-kv-summary prog topo best-k)))
                    (if (not (spine-slab-topology-fingerprint-match?
                               (spine-slab-entry-topo-ng best-e) lng
                               (spine-slab-entry-topo-ns best-e) lns
                               (spine-slab-entry-topo-rec-b best-e) lrec
                               (spine-slab-entry-topo-gbpt best-e) lgbpt
                               (spine-slab-entry-topo-sbpt best-e) lsbpt))
                      (begin
                        (atomic-fxbox-fetch-add! lg.cross-scope-rejects-b 1 (memory-order acquire-release))
                        0)
                      (let-values (((m-ok? _tb)
                                    (ics-direct-live-mount-emkv2-transient! prog topo raw stoks)))
                        (if (not m-ok?)
                          0
                          (begin
                            (gpu-prog-restore-oopp-cursors! prog best-k #f #f)
                            (set! lg.seq (fx+ lg.seq 1))
                            (set! (spine-slab-entry-last-use-seq best-e) lg.seq)
                            (atomic-fxbox-fetch-add! lg.slab-restores-b 1 (memory-order acquire-release))
                            (atomic-fxbox-fetch-add! lg.slab-tokens-saved-b best-k (memory-order acquire-release))
                            best-k))))))))))))))

(def (slot-spine-slab-ledger-stats ledger) => :list
  (if (not (slot-spine-slab-ledger? ledger))
    '()
    (using (lg ledger :- slot-spine-slab-ledger)
      `((branches-tracked    . ,(length lg.branches))
        (max-branches        . ,lg.max-branches)
        (lcp-hits            . ,(atomic-fxbox-ref lg.lcp-hits-b (memory-order acquire)))
        (cross-scope-rejects . ,(atomic-fxbox-ref lg.cross-scope-rejects-b (memory-order acquire)))
        (cross-scope-hits    . ,(atomic-fxbox-ref lg.cross-scope-hits-b (memory-order acquire)))
        (evictions           . ,(atomic-fxbox-ref lg.evictions-b (memory-order acquire)))
        (anchors-pinned      . ,(atomic-fxbox-ref lg.anchors-pinned-b (memory-order acquire)))
        (slab-count          . ,(length lg.slabs))
        (slab-host-mb        . ,(/ (exact->inexact lg.slab-host-bytes) 1048576.0))
        (slab-spills         . ,(atomic-fxbox-ref lg.slab-spills-b (memory-order acquire)))
        (slab-restores       . ,(atomic-fxbox-ref lg.slab-restores-b (memory-order acquire)))
        (slab-tokens-saved   . ,(atomic-fxbox-ref lg.slab-tokens-saved-b (memory-order acquire)))
        (slab-evictions             . ,(atomic-fxbox-ref lg.slab-evictions-b (memory-order acquire)))
        (slab-faults                . ,(atomic-fxbox-ref lg.slab-faults-b (memory-order acquire)))
        (slab-zero-drift-certified  . ,(atomic-fxbox-ref lg.slab-zero-drift-cert-b (memory-order acquire)))
        (slab-drift-rejects         . ,(atomic-fxbox-ref lg.slab-drift-rejects-b (memory-order acquire)))
        (stratum-boundaries-projected . ,(atomic-fxbox-ref lg.stratum-bnds-proj-b (memory-order acquire)))))))
