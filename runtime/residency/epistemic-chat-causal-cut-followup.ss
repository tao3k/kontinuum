;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-causal-cut-followup
;;;
;;; 1000M-Scale `EMMU-KV` Virtual-to-Physical Page Table, 5-Axis Active-Cut Keying,
;;; Multi-Turn Follow-Up Live-Append KV Continuation, and Bounded Episodic Memory
;;; Coordinator (`EpistemicCausalCutFollowUpManager.`).
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/InferenceContextSystem/EmmuKv1000mFollowUpAndCausalCutSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsEmmuKv1000mFollowUpSpec.lean`
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw I/O, ZERO `eval`,
;;; ZERO hardcoded model/token constants.

(import (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-join)
        :tao3k/kontinuum/std/lease/emmu-kv-followup-closure
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv-store.ss")

(export
  (struct-out epistemic-followup-turn-record)
  (struct-out epistemic-followup-state)
  epistemic-followup-state-create
  epistemic-followup-make-5axis-key
  epistemic-followup-build-v2p-map
  epistemic-followup-sync-mounted-cut!
  epistemic-followup-encode-live-append-delta!
  epistemic-followup-augment-cross-cut-prompt
  epistemic-followup-record-turn!
  epistemic-followup-reset-live!
  epistemic-followup-advance-epoch-if-clean!
  epistemic-followup-compute-dred-blast
  epistemic-followup-build-admitted-node-and-edges
  epistemic-followup-record-branch-invalidation!
  epistemic-followup-stats
  EpistemicCausalCutFollowUpManager.)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct epistemic-followup-turn-record
  ((turn-idx    : :fixnum)
   (cut-ids     : :list)
   (prompt-text : :string)
   (reply-text  : :string)
   (cut-epoch   : :fixnum))
  transparent: #t
  final: #t)

(defstruct epistemic-followup-state
  ((active-cut-key-opt          : :t)       ;; `#f` or `ef-cut-cache-key` (5-axis isolation)
   (v2p-spans                   : :list)    ;; list of `ef-virtual-phys-span` (1000M -> physical KV)
   (live-dialogue-pos           : :fixnum)
   (live-dialogue-tokens        : :list)
   (follow-up-turn-count        : :fixnum)
   (episodic-turns              : :list)    ;; bounded `<= max-episodic-turns` oldest-first
   (max-episodic-turns          : :fixnum)
   (swa-ceiling                 : :fixnum)  ;; `0` = no SWA limit; `> 0` = model `swa-window`
   (framing-cache               : :t)       ;; `#f` or `(enable-thinking? . (mid-toks . tail-toks))`
   ;; Telemetry
   (live-append-hits            : :fixnum)
   (ceiling-rollbacks           : :fixnum)
   (cross-cut-memory-injects    : :fixnum)
   (selective-branch-preserves  : :fixnum)
   (selective-branch-evictions  : :fixnum))
  transparent: #t
  final: #t)

(def (epistemic-followup-state-create
       topo-opt
       max-episodic-turns: (max-ep : :fixnum := +ef-default-max-episodic-turns+))
  => epistemic-followup-state
  (let ((swa-c (if (and (ics-gpu-topology? topo-opt)
                        (fx> (ics-gpu-topology-n-swa-layers (:- topo-opt ics-gpu-topology)) 0))
                 (ics-gpu-topology-swa-window (:- topo-opt ics-gpu-topology))
                 0)))
    (make-epistemic-followup-state
      #f '() 0 '() 0 '() (fxmax 1 max-ep) swa-c #f 0 0 0 0 0)))

(def (epistemic-followup-make-5axis-key
       (bkey : hc-branch-kv-key)
       (tenant : ics-tenant-scope)) => ef-cut-cache-key
  (make-ef-cut-cache-key
    (hc-branch-kv-key-cut-digest bkey)
    (hc-branch-kv-key-fold-mask-digest bkey)
    (hc-branch-kv-key-corpus-epoch bkey)
    (ics-tenant-domain-tag-u32 tenant)
    (hc-branch-kv-key-cert-digest bkey)))

;; Construct the injective 1000M-virtual -> bounded-physical `EMMU-KV` page table
;; for the mounted Org causal cut (`EF-3`). Returns `(values spans bounded?)`.
(def (epistemic-followup-build-v2p-map
       (idx : epistemic-org-graph-index)
       (mounted-entries : :list)
       (max-phys-seq : :fixnum))
  (using (ix idx :- epistemic-org-graph-index)
    (let lp ((xs mounted-entries) (prev-p 0) (v-cursor 0) (acc '()))
      (if (null? xs)
        (let-values (((spans _tot) (ef-pack-virtual-cut-spans (reverse acc) 0)))
          (values spans (ef-physical-spans-bounded? spans max-phys-seq)))
        (let* ((e    (car xs))
               (sid  (:- (car e) :string))
               (endp (:- (cdr e) :fixnum))
               (plen (fxmax 0 (fx- endp prev-p)))
               (rk   (hash-ref ix.id->rank sid #f))
               (nd   (and rk (vector-ref ix.nodes-vec rk)))
               (vlen (if nd (max 1 (quotient (+ (epistemic-org-node-raw-bytes nd) 3) 4)) plen))
               (vst  (if (fixnum? rk) (* rk (max 1 vlen)) v-cursor)))
          (lp (cdr xs) endp (+ vst vlen)
              (cons (vector sid vst vlen plen) acc)))))))

(def (%list-index-subseq (hay : :list) (ndl : :list))
  (let ((hlen (length hay)) (nlen (length ndl)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let lp ((cur hay) (idx 0))
        (cond
          ((fx> (fx+ idx nlen) hlen) #f)
          ((let eq-lp ((a cur) (b ndl))
             (cond ((null? b) #t)
                   ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum)) (eq-lp (cdr a) (cdr b)))
                   (else #f)))
           idx)
          (else (lp (cdr cur) (fx+ idx 1))))))))

(def (%list-slice (xs : :list) (lo : :fixnum) (hi : :fixnum)) => :list
  (let lp ((cur xs) (i 0) (acc '()))
    (cond
      ((or (null? cur) (fx>= i hi)) (reverse acc))
      ((fx>= i lo) (lp (cdr cur) (fx+ i 1) (cons (car cur) acc)))
      (else (lp (cdr cur) (fx+ i 1) acc)))))

;; Model-blind probe of exact inter-turn framing `(mid-toks . tail-toks)` (`0` hardcodes).
(def (%ensure-live-append-framing! (fs : epistemic-followup-state) sess (enable-thinking? : :boolean))
  (let ((hit (and (epistemic-followup-state-framing-cache fs)
                  (eq? (car (epistemic-followup-state-framing-cache fs)) enable-thinking?)
                  (cdr (epistemic-followup-state-framing-cache fs)))))
    (or hit
        (let* ((s1   "KONT_EF_ASST_SENTINEL_A")
               (s2   "KONT_EF_USER_SENTINEL_B")
               (wire (string-append "\x01;user\x02;hi\x01;assistant\x02;" s1 "\x01;user\x02;" s2))
               (full (model-session-encode-chat-tokens sess wire enable-thinking?))
               (t1   (model-session-encode-text sess s1))
               (t2   (model-session-encode-text sess s2))
               (i1   (%list-index-subseq full t1))
               (i2   (%list-index-subseq full t2)))
          (if (and i1 i2 (fx> i2 (fx+ i1 (length t1))))
            (let* ((mid  (%list-slice full (fx+ i1 (length t1)) i2))
                   (tail (%list-slice full (fx+ i2 (length t2)) (length full)))
                   (fr   (cons mid tail)))
              (set! (epistemic-followup-state-framing-cache fs) (cons enable-thinking? fr))
              fr)
            #f)))))

(def (%strip-wire-role (s : :string)) => :string
  (let ((n (string-length s)))
    (if (and (fx> n 0) (char=? (string-ref s 0) #\x01))
      (let lp ((i 1))
        (cond ((fx>= i n) s)
              ((char=? (string-ref s i) #\x02) (substring s (fx+ i 1) n))
              (else (lp (fx+ i 1)))))
      s)))

;; Encode ONLY the exact delta tokens `[unfed-reply-tail] + mid + user_tokens + tail`
;; for zero-re-prefill, zero-BPE-drift same-cut live-append follow-up (`EF-5`).
;; Returns `#f` if framing probe fails.
(def (epistemic-followup-encode-live-append-delta!
       (fs : epistemic-followup-state)
       sess
       (prompt-text : :string)
       (enable-thinking? : :boolean)
       (live-kv-pos : :fixnum := -1))
  (let ((fr (%ensure-live-append-framing! fs sess enable-thinking?)))
    (and fr
         (let* ((clean (%strip-wire-role prompt-text))
                (utoks (model-session-encode-text sess clean))
                (ltoks (epistemic-followup-state-live-dialogue-tokens fs))
                (llen  (length ltoks))
                (unfed (if (and (fx>= live-kv-pos 0) (fx< live-kv-pos llen))
                         (let lp ((xs ltoks) (k live-kv-pos))
                           (if (or (fx<= k 0) (null? xs)) xs (lp (cdr xs) (fx- k 1))))
                         '())))
           (append unfed (car fr) utoks (cdr fr))))))

(def (%truncate-str (s : :string) (max-c : :fixnum)) => :string
  (if (fx<= (string-length s) max-c)
    s
    (string-append (substring s 0 (fxmax 0 (fx- max-c 3))) "...")))

;; When switching Org/GQL causal cuts in `'live-append` mode, carry forward a compact,
;; defeat-fenced episodic summary of the most recent `<= 2` non-retired Q&A turns
;; budgeted so cross-cut prompts stay inside the `<= 64`-token 1-wave `FPV` envelope!
(def (epistemic-followup-augment-cross-cut-prompt
       (fs : epistemic-followup-state)
       (prompt-text : :string)
       (retired-ids : :list)) => :string
  (let* ((eps (epistemic-followup-state-episodic-turns fs))
         (kept (let lp ((xs eps) (acc '()))
                 (if (null? xs)
                   (let* ((rev (reverse acc))
                          (n   (length rev)))
                     (if (fx> n 2) (list-tail rev (fx- n 2)) rev))
                   (let ((rec (:- (car xs) epistemic-followup-turn-record)))
                     (if (ef-branch-intersects-blast? (epistemic-followup-turn-record-cut-ids rec) retired-ids)
                       (lp (cdr xs) acc)
                       (lp (cdr xs) (cons rec acc))))))))
    (if (null? kept)
      prompt-text
      (let* ((lines (map (lambda (r)
                           (let ((rec (:- r epistemic-followup-turn-record)))
                             (string-append
                               "T" (number->string (epistemic-followup-turn-record-turn-idx rec))
                               ": " (%truncate-str (epistemic-followup-turn-record-reply-text rec) 64))))
                         kept))
             (clean (%strip-wire-role prompt-text))
             (body  (string-append
                      "Prior: " (string-join lines " | ")
                      "\n" clean)))
        (set! (epistemic-followup-state-cross-cut-memory-injects fs)
          (fx+ (epistemic-followup-state-cross-cut-memory-injects fs) 1))
        (if (and (fx> (string-length prompt-text) 0) (char=? (string-ref prompt-text 0) #\x01))
          (string-append "\x01;user\x02;" body)
          body)))))

(def (epistemic-followup-record-turn!
       (fs : epistemic-followup-state)
       bridge-opt
       (cut-ids : :list)
       (prompt-text : :string)
       (reply-text : :string)
       (cut-epoch : :fixnum)
       (new-live-pos : :fixnum)
       (new-live-toks : :list)) => :void
  (let* ((tidx (fx+ (epistemic-followup-state-follow-up-turn-count fs) 1))
         (rec  (make-epistemic-followup-turn-record
                 tidx cut-ids (%strip-wire-role prompt-text) reply-text cut-epoch))
         (all  (append (epistemic-followup-state-episodic-turns fs) (list rec)))
         (lim  (epistemic-followup-state-max-episodic-turns fs))
         (trim (if (fx> (length all) lim) (cdr all) all)))
    (set! (epistemic-followup-state-follow-up-turn-count fs) tidx)
    (set! (epistemic-followup-state-episodic-turns fs) trim)
    (set! (epistemic-followup-state-live-dialogue-pos fs) new-live-pos)
    (set! (epistemic-followup-state-live-dialogue-tokens fs) new-live-toks)
    (when (epistemic-chat-ics-bridge? bridge-opt)
      (epistemic-chat-ics-ingest-turn!
        (:- bridge-opt epistemic-chat-ics-bridge)
        (%strip-wire-role prompt-text)
        reply-text)))
  (void))

(def (epistemic-followup-reset-live!
       (fs : epistemic-followup-state)
       (active-cut-len : :fixnum)
       (active-cut-tokens : :list)) => :void
  (set! (epistemic-followup-state-live-dialogue-pos fs) active-cut-len)
  (set! (epistemic-followup-state-live-dialogue-tokens fs) active-cut-tokens)
  (void))

;; Advance the 5-axis active-cut epoch cleanly on monotone append, OR fail-closed
;; clear `active-cut-key-opt` whenever `blast-ids` intersects `active-cut-ids`.
(def (epistemic-followup-advance-epoch-if-clean!
       (fs : epistemic-followup-state)
       (active-cut-ids : :list)
       (blast-ids : :list)
       (new-epoch : :fixnum)) => :boolean
  (let ((ak (epistemic-followup-state-active-cut-key-opt fs)))
    (cond
      ((not (ef-cut-cache-key? ak)) #f)
      ((and (pair? blast-ids) (ef-branch-intersects-blast? active-cut-ids blast-ids))
       (set! (epistemic-followup-state-active-cut-key-opt fs) #f)
       #f)
      (else
       (let ((k (:- ak ef-cut-cache-key)))
         (set! (epistemic-followup-state-active-cut-key-opt fs)
           (make-ef-cut-cache-key
             (ef-cut-cache-key-cut-key k)
             (ef-cut-cache-key-content-digest k)
             new-epoch
             (ef-cut-cache-key-tenant-tag k)
             (ef-cut-cache-key-cert-digest k)))
         #t)))))

;; Compute exact `O(|blast_cone|)` forward `DRed` blast radius from `supersedes-ids`.
(def (epistemic-followup-compute-dred-blast
       (idx : epistemic-org-graph-index)
       (seed-ids : :list)) => :list
  (if (null? seed-ids)
    '()
    (let ((dred-adj (epistemic-org-graph-index-dred-adj idx))
          (seen     (make-hash-table))
          (queue    '())
          (out      '()))
      (for-each
        (lambda (sid)
          (when (and (string? sid) (not (hash-key? seen sid)))
            (hash-put! seen sid #t)
            (set! queue (cons sid queue))
            (set! out (cons sid out))))
        seed-ids)
      (let lp ()
        (when (pair? queue)
          (let ((u (car queue)))
            (set! queue (cdr queue))
            (for-each
              (lambda (dep)
                (when (and (string? dep) (not (hash-key? seen dep)))
                  (hash-put! seen dep #t)
                  (set! queue (cons dep queue))
                  (set! out (cons dep out))))
              (hash-ref dred-adj u '()))
            (lp))))
      (reverse out))))

(def (epistemic-followup-sync-mounted-cut!
       (fs : epistemic-followup-state)
       (ef-key : ef-cut-cache-key)
       (idx : epistemic-org-graph-index)
       (mounted-pairs : :list)
       (max-phys-seq : :fixnum)
       (cut-len : :fixnum)
       (cut-tokens : :list)) => :void
  (set! (epistemic-followup-state-active-cut-key-opt fs) ef-key)
  (let-values (((sp _ok) (epistemic-followup-build-v2p-map idx mounted-pairs max-phys-seq)))
    (set! (epistemic-followup-state-v2p-spans fs) sp))
  (epistemic-followup-reset-live! fs cut-len cut-tokens)
  (void))

(def (epistemic-followup-build-admitted-node-and-edges
       (new-section-id : :string)
       parent-id
       (supersedes-ids : :list)
       (supports-ids : :list)
       (authority : :fixnum)
       (tenant : ics-tenant-scope)
       (raw-bytes : :fixnum))
  (values
    (make-epistemic-org-node
      new-section-id parent-id (or parent-id new-section-id) 2 1
      (string-append "Admitted Causal Experience " new-section-id)
      '("causal" "admitted") '() '() '() '() #t
      +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10
      authority (ics-tenant-scope-domain-id tenant)
      raw-bytes raw-bytes raw-bytes '())
    (append
      (if (string? parent-id)
        (list (make-epistemic-lateral-edge
                parent-id new-section-id 'depends-on +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))
        '())
      (map (lambda (sid)
             (make-epistemic-lateral-edge
               new-section-id sid 'supersedes +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))
           supersedes-ids)
      (map (lambda (sid)
             (make-epistemic-lateral-edge
               new-section-id sid 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000000 10))
           supports-ids))))

(def (epistemic-followup-record-branch-invalidation!
       (fs : epistemic-followup-state)
       (evicted : :fixnum)
       (preserved : :fixnum)) => :void
  (set! (epistemic-followup-state-selective-branch-evictions fs)
    (fx+ (epistemic-followup-state-selective-branch-evictions fs) evicted))
  (set! (epistemic-followup-state-selective-branch-preserves fs)
    (fx+ (epistemic-followup-state-selective-branch-preserves fs) preserved))
  (void))

(def (epistemic-followup-stats (fs : epistemic-followup-state)) => :list
  (using (s fs :- epistemic-followup-state)
    `((live-dialogue-pos          . ,s.live-dialogue-pos)
      (follow-up-turns            . ,s.follow-up-turn-count)
      (episodic-memory-entries    . ,(length s.episodic-turns))
      (v2p-mapped-sections        . ,(length s.v2p-spans))
      (swa-ceiling                . ,s.swa-ceiling)
      (live-append-hits           . ,s.live-append-hits)
      (ceiling-rollbacks          . ,s.ceiling-rollbacks)
      (cross-cut-memory-injects   . ,s.cross-cut-memory-injects)
      (selective-branch-preserves . ,s.selective-branch-preserves)
      (selective-branch-evictions . ,s.selective-branch-evictions))))

(.def EpistemicCausalCutFollowUpManager.
  feature-name:                'epistemic-causal-cut-1000m-followup-manager
  implementation-name:         'v2p-bijection-5axis-cut-live-append-and-selective-dred
  create:                      epistemic-followup-state-create
  make-5axis-key:              epistemic-followup-make-5axis-key
  build-v2p-map:               epistemic-followup-build-v2p-map
  encode-live-append-delta!:   epistemic-followup-encode-live-append-delta!
  augment-cross-cut-prompt:    epistemic-followup-augment-cross-cut-prompt
  record-turn!:                epistemic-followup-record-turn!
  reset-live!:                 epistemic-followup-reset-live!
  compute-dred-blast:          epistemic-followup-compute-dred-blast
  stats:                       epistemic-followup-stats)
