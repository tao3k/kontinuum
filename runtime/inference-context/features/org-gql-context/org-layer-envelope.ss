;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-layer-envelope
;;;
;;; Native `:clan/poo` C4 Object-Layer Decomposer for Org Programs & Structural
;;; Turn Envelope (`Runtime.InferenceContext` Feature `+org-gql-context`).
;;;
;;; Design Principle:
;;;   - `:clan/poo` is natively C4-linearized with built-in lazy slot evaluation
;;;     and O(1) slot hash caching (`%instance` layout + `compute-precedence-list!`).
;;;   - Therefore, we do NOT invent a bespoke Merkle block struct or parallel
;;;     hash-chain mechanism. Each Org Headline (`*`/`**`/`***`) or Paragraph /
;;;     `#+BEGIN_SRC` block IS directly a lazy `:clan/poo` Object Layer inheriting
;;;     from its immediate predecessor `(:: @ parent-layer)`:
;;;         `Root -> L_0 (P1) -> L_1 (P2) -> L_2 (P3) -> L_3 (P4) -> L_4 (P5)`
;;;   - Walking `(compute-precedence-list! top-org-layer)` yields the canonical
;;;     linear C4 precedence list `[L_0, ..., L_{n-1}]`.
;;;   - Editing `P5 -> P5'` (or `P2 -> P2'`) drops the stale POO layer(s) and
;;;     composes the new layer(s) on top of the untouched ancestor POO layer:
;;;     `L_0..L_3` (or `L_0`) preserve exact layer identity & digest (`100%` KV hit)
;;;     while unrequested `prefix-wire` slots remain lazy (`#f` until touched).
;;;   - Lives strictly in `Runtime.InferenceContext`: ZERO `runtime/residency`,
;;;     ZERO `models/`, ZERO GPU buffer handles, ZERO C/FFI, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .o .@ object? compute-precedence-list!)
        (only-in :std/list/list filter)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string
                 c4-stable-sort
                 c4-pic-eligible-ids)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 str-find-sub)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-estimate-calibrated-bpe-tokens)
        "../kv-hit-lattice/structural-kv-policy.ss"
        "./org-contract.ss")

(export
  (struct-out ics-resolved-turn-envelope)
  current-structural-turn-envelope
  ics-envelope-fast-has-org-strata?
  ics-envelope-fast-has-org-headlines?
  make-org-root-layer
  make-org-block-layer
  make-org-turn-layer
  ics-build-org-c4-layer
  org-layer-precedence-chain
  org-layer-select-checkpoints
  org-layer-estimate-hit-layers
  ics-envelope-canonical-sort-specs
  ics-envelope-after-edges
  ics-envelope-pic-orthogonal-ids
  ics-build-structural-turn-envelope)

;; Thread/actor-local single-turn handoff carrying the `Runtime.InferenceContext`
;; resolved structural envelope (with its `:clan/poo` C4 `top-org-layer`) into
;; downstream physical slab execution.
(def current-structural-turn-envelope (make-parameter #f))

(defstruct ics-resolved-turn-envelope
  ((has-org-structure?   : :boolean)  ;; #t when explicit `:EMUU_STRATUM:` Star-Causal sections exist
   (has-org-c4-layers?   : :boolean)  ;; #t when Org program has >= 2 composed `:clan/poo` C4 object layers
   (single-user-org?     : :boolean)
   (turns-wire           : :string)
   (anchor-section       : :t)        ;; `ics-org-element-section-spec` (`:EMUU_STRATUM: 0`) or `#f`
   (anchor-digest        : :string)
   (raw-sections         : :list)
   (sibling-sections     : :list)     ;; Stratum-1 sections in input order
   (canonical-sections   : :list)     ;; C4 canonical order `(stratum, c4-rank, content-digest, id)`
   (reordered?           : :boolean)
   (after-edges          : :list)     ;; `((src-id . dst-id) ...)` from `:AFTER:` + `:DEPENDS_ON:`
   (pic-orthogonal-ids   : :list)     ;; C4 PIC-eligible orthogonal leaf section IDs
   (verify-track         : :symbol)   ;; `'strict-bit-zero-ulp` | `'measure-conserving-splice`
   (tenant-domain        : :string)
   (tenant-tag           : :fixnum)
   (anchor-prefix-wire   : :string)   ;; exact chat wire truncated right after Stratum-0 Anchor
   (sections-end-wire    : :string)   ;; exact chat wire truncated right after last Stratum-1 Org section
   (org-spine-spans      : :list)     ;; estimated `(lo . hi)` spans for Six-Law OOPP SL-4 protection
   (top-org-layer        : :t)        ;; composed top `:clan/poo` C4 Object Layer (or `#f`)
   (doc-key              : :string)   ;; sibling-branch isolation key (Spec `:ID:` or `L_0` digest)
   (canonical-prefix-boundaries : :list)) ;; ascending `((level chain-digest prefix-wire) ...)` for arbitrary-depth `:EMUU_PREFIX_LEVEL:` (`Theorems 118-119`)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#ics-resolved-turn-envelope)

;; Pure `\x01;role\x02;body` chat wire decoder (zero `models/` dependency).
(def (%parse-turns-wire (wire : :string)) => :list
  (let ((n (string-length wire))
        (c1 (integer->char 1))
        (c2 (integer->char 2)))
    (if (or (fx= n 0) (not (char=? (string-ref wire 0) c1)))
      (if (fx> n 0) (list (cons "user" wire)) '())
      (let lp ((i 0) (acc '()))
        (if (fx>= i n)
          (reverse acc)
          (let ((r-start (if (char=? (string-ref wire i) c1) (fx+ i 1) i)))
            (let find-c2 ((j r-start))
              (if (or (fx>= j n) (char=? (string-ref wire j) c2))
                (let ((role (substring wire r-start j))
                      (b-start (if (fx< j n) (fx+ j 1) n)))
                  (let find-next ((k b-start))
                    (if (or (fx>= k n) (char=? (string-ref wire k) c1))
                      (lp k (cons (cons role (substring wire b-start k)) acc))
                      (find-next (fx+ k 1)))))
                (find-c2 (fx+ j 1))))))))))

(def (%env-encode-turns-wire (turns : :list)) => :string
  (let ((p1 (string (integer->char 1))) (p2 (string (integer->char 2))))
    (apply string-append
           (map (lambda (rc)
                  (string-append p1 (if (string? (car rc)) (:- (car rc) :string) "user")
                                 p2 (if (string? (cdr rc)) (:- (cdr rc) :string) "")))
                turns))))

;; O(1) structural guard for explicit `:EMUU_STRATUM:` Star-Causal documents.
(def (ics-envelope-fast-has-org-strata? (turns-str : :string)) => :boolean
  (let ((p (str-find-sub turns-str ":EMUU_STRATUM:")))
    (and (fixnum? p) (fx>= p 0))))

;; O(1) guard for ANY plain Org document (`* ` headline at turn start or `\n* `).
(def (ics-envelope-fast-has-org-headlines? (turns-str : :string)) => :boolean
  (or (let ((p1 (str-find-sub turns-str "\x02;* "))) (and (fixnum? p1) (fx>= p1 0)))
      (let ((p2 (str-find-sub turns-str "\n* "))) (and (fixnum? p2) (fx>= p2 0)))))

(def (%env-tenant-tag (dom : :string)) => :fixnum
  (fx+ 1 (:- (bitwise-and (c4-fnv1a-64-string dom) #x3FFFFFFE) :fixnum)))

(def (%env-utf8-slice-prefix (s : :string) (byte-end : :fixnum)) => :string
  (let* ((u8  (string->utf8 s))
         (len (u8vector-length u8))
         (lim (fxmin len (fxmax 0 byte-end))))
    (if (fx>= lim len) s (utf8->string (subu8vector u8 0 lim)))))

(def (%env-extract-drawer-prop (raw : :string) (key : :string))
  (let* ((needle (string-append ":" key ":"))
         (p      (str-find-sub raw needle)))
    (if (not (and (fixnum? p) (fx>= p 0)))
      #f
      (let* ((start (fx+ p (string-length needle)))
             (n     (string-length raw))
             (eol   (let lp ((i start))
                      (if (or (fx>= i n) (char=? (string-ref raw i) #\newline) (char=? (string-ref raw i) #\return))
                        i (lp (fx+ i 1)))))
             (val   (let trim-l ((i start))
                      (if (and (fx< i eol) (or (char=? (string-ref raw i) #\space) (char=? (string-ref raw i) #\tab)))
                        (trim-l (fx+ i 1))
                        (let trim-r ((j (fx- eol 1)))
                          (if (and (fx>= j i) (or (char=? (string-ref raw j) #\space) (char=? (string-ref raw j) #\tab)))
                            (trim-r (fx- j 1))
                            (if (fx< j i) "" (substring raw i (fx+ j 1)))))))))
        (and (fx> (string-length val) 0) val)))))

(def (%env-partition-sections (specs : :list))
  (let ((anc (let lp ((xs specs))
               (cond ((null? xs) #f)
                     ((fx= (ics-org-element-section-spec-emmu-stratum (car xs)) 0) (car xs))
                     (else (lp (cdr xs)))))))
    (if (not anc)
      (values #f '() specs)
      (let ((sibs (filter (lambda (s)
                            (and (not (eq? s anc))
                                 (fx= (ics-org-element-section-spec-emmu-stratum s) 1)))
                          specs))
            (ephs (filter (lambda (s)
                            (and (not (eq? s anc))
                                 (fx>= (ics-org-element-section-spec-emmu-stratum s) 2)))
                          specs)))
        (values anc sibs ephs)))))

;; Deterministic C4 canonical sibling sort: `(stratum, c4-rank, content-digest, id)`.
(def (ics-envelope-canonical-sort-specs (siblings : :list)) => :list
  (c4-stable-sort
    siblings
    (lambda (a b)
      (let ((sa (ics-org-element-section-spec-emmu-stratum a))
            (sb (ics-org-element-section-spec-emmu-stratum b))
            (ra (ics-org-element-section-spec-c4-rank a))
            (rb (ics-org-element-section-spec-c4-rank b))
            (da (ics-org-element-section-spec-content-digest a))
            (db (ics-org-element-section-spec-content-digest b))
            (ia (ics-org-element-section-spec-id a))
            (ib (ics-org-element-section-spec-id b)))
        (cond
          ((not (fx= sa sb)) (fx< sa sb))
          ((not (fx= ra rb)) (fx< ra rb))
          ((not (string=? da db)) (string<? da db))
          (else (string<? ia ib)))))))

;; Build directed causal dependency edges `((src-id . dst-id) ...)` from `:AFTER:` + `:DEPENDS_ON:`.
(def (ics-envelope-after-edges (specs : :list)) => :list
  (let ((edges '()))
    (for-each
      (lambda (s)
        (let ((sid (ics-org-element-section-spec-id s)))
          (for-each
            (lambda (dep) (set! edges (cons (cons dep sid) edges)))
            (ics-org-element-section-spec-after-ids s))))
      specs)
    (reverse edges)))

;; Project C4 Tier-2 PIC-eligible orthogonal sibling section IDs via `c4-pic-eligible-ids`.
(def (ics-envelope-pic-orthogonal-ids (anchor-id : :string) (siblings : :list)) => :list
  (let ((tbl (make-hash-table))
        (ids '()))
    (for-each
      (lambda (s)
        (let* ((sid  (ics-org-element-section-spec-id s))
               (deps (filter (lambda (d) (not (string=? d anchor-id)))
                             (ics-org-element-section-spec-after-ids s))))
          (hash-put! tbl sid (vector sid (fxmax 3 (ics-org-element-section-spec-emmu-stratum s)) deps))
          (set! ids (cons sid ids))))
      siblings)
    (c4-pic-eligible-ids
      tbl (reverse ids)
      (lambda (nd) (:- (vector-ref nd 1) :fixnum))
      (lambda (_nd) #f)
      (lambda (nd) (vector-ref nd 2))
      (lambda (_nd) #f))))

(def (%make-empty-envelope (turns-str : :string)) => ics-resolved-turn-envelope
  (make-ics-resolved-turn-envelope
    #f #f #f turns-str #f "" '() '() '() #f '() '()
    'strict-bit-zero-ulp "worker-chat" (%env-tenant-tag "worker-chat")
    "" "" '() #f "" '()))

(def (%str-prefix-ci? (s : :string) (pfx : :string)) => :boolean
  (let ((ns (string-length s)) (np (string-length pfx)))
    (and (fx>= ns np)
         (let lp ((i 0))
           (cond ((fx>= i np) #t)
                 ((char-ci=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%org-headline-level (line : :string)) => :fixnum
  (let ((n (string-length line)))
    (let lp ((i 0))
      (cond
        ((and (fx< i n) (char=? (string-ref line i) #\*)) (lp (fx+ i 1)))
        ((and (fx> i 0) (fx< i n) (char=? (string-ref line i) #\space)) i)
        (else 0)))))

(def (%line-blank? (line : :string)) => :boolean
  (let ((n (string-length line)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) #t)
        ((memv (string-ref line i) '(#\space #\tab #\return #\newline)) (lp (fx+ i 1)))
        (else #f)))))

;; ============================================================================
;; Native `:clan/poo` C4 Object Layers for Org Headlines & Paragraphs
;; ============================================================================
;; Root prototype layer anchoring the pre-turn wire context.
(def (make-org-root-layer (pre-turns : :list) (org-role : :string) (org-body : :string))
  (let* ((pre-w  (%env-encode-turns-wire pre-turns))
         (seed-h (number->string (c4-fnv1a-64-string (string-append "org-c4|" pre-w "|" org-role)) 16)))
    (.o (layer-index  := -1)
        (layer-id     := "org-c4-root")
        (layer-level  := 0)
        (byte-start   := 0)
        (byte-end     := 0)
        (parent-layer := #f)
        (pre-turns    := pre-turns)
        (org-role     := org-role)
        (org-body     := org-body)
        (layer-digest := seed-h))))

;; Compose a child `:clan/poo` Object Layer directly inheriting from `parent-layer`.
;; All heavy fields (`content-digest`, `layer-digest`, `prefix-wire`) are LAZY
;; and O(1)-cached inside `:clan/poo`'s `%instance` layout table!
(def (make-org-block-layer
       parent-layer
       (idx : :fixnum)
       (level : :fixnum)
       (byte-start : :fixnum)
       (byte-end : :fixnum))
  (let ((lid (string-append "org-layer-" (number->string idx))))
    (.o (:: @ parent-layer)
        (layer-index  := idx)
        (layer-id     := lid)
        (layer-level  := level)
        (byte-start   := byte-start)
        (byte-end     := byte-end)
        (parent-layer := parent-layer)
        raw-text:
          (substring (:- (.@ @ org-body) :string)
                     (:- (.@ @ byte-start) :fixnum)
                     (:- (.@ @ byte-end) :fixnum))
        content-digest:
          (number->string (c4-fnv1a-64-string (:- (.@ @ raw-text) :string)) 16)
        layer-digest:
          (number->string
            (c4-fnv1a-64-string
              (string-append "c4|" (:- (.@ parent-layer layer-digest) :string)
                             "|"   (:- (.@ @ content-digest) :string)))
            16)
        prefix-wire:
          (%env-encode-turns-wire
            (append (:- (.@ @ pre-turns) :list)
                    (list (cons (:- (.@ @ org-role) :string)
                                (substring (:- (.@ @ org-body) :string)
                                           0
                                           (:- (.@ @ byte-end) :fixnum)))))))))

;; Compose a multi-turn child `:clan/poo` Object Layer (e.g. an Evolution round
;; `(assistant proposal + user verified telemetry delta)`) directly on top of
;; `parent-layer` in the SAME linear C4 precedence chain!
(def (make-org-turn-layer
       parent-layer
       (idx : :fixnum)
       (turn-text : :string)
       (prefix-turns : :list))
  (let* ((lid   (string-append "org-turn-" (number->string idx)))
         (p-end (:- (.@ parent-layer byte-end) :fixnum))
         (c-end (fx+ p-end (string-length turn-text))))
    (.o (:: @ parent-layer)
        (layer-index  := idx)
        (layer-id     := lid)
        (layer-level  := 1)
        (byte-start   := p-end)
        (byte-end     := c-end)
        (parent-layer := parent-layer)
        (raw-text     := turn-text)
        content-digest:
          (number->string (c4-fnv1a-64-string (:- (.@ @ raw-text) :string)) 16)
        layer-digest:
          (number->string
            (c4-fnv1a-64-string
              (string-append "c4|" (:- (.@ parent-layer layer-digest) :string)
                             "|"   (:- (.@ @ content-digest) :string)))
            16)
        prefix-wire:
          (%env-encode-turns-wire prefix-turns))))

;; Extract the canonical linear C4 precedence list `[L_0, L_1, ..., L_{n-1}]`
;; directly from `:clan/poo`'s native `compute-precedence-list!` (dropping root).
(def (org-layer-precedence-chain top-layer) => :list
  (if (not (object? top-layer))
    '()
    (let ((rev (:- (reverse (compute-precedence-list! top-layer)) :list)))
      ;; `rev` is `[Root, L_0, L_1, ..., L_{n-1}]`; drop Root (`layer-index = -1`).
      (if (and (pair? rev) (fx< (:- (.@ (car rev) layer-index) :fixnum) 0))
        (:- (cdr rev) :list)
        rev))))

;; Single-pass O(N) Org Program + Multi-Turn Evolution Stack -> Composed `:clan/poo`
;; C4 Object Layer.
;; Never splits inside `#+BEGIN_SRC ... #+END_SRC` blocks or `:PROPERTIES: ... :END:` drawers!
;; When `post-turns` (subsequent `(assistant, user)` Evolution rounds) are present,
;; each completed `(assistant, user)` round pair (or trailing turn) stacks cleanly
;; as a child `:clan/poo` C4 Object Layer on top of the Org turn's top layer!
(def (ics-build-org-c4-layer
       (org-body : :string)
       (pre-turns : :list)
       (org-role : :string)
       (post-turns : :list := '()))
  (let* ((n       (string-length org-body))
         (spans   '())
         (cur-st  0)
         (cur-lv  0)
         (in-src? #f)
         (in-drw? #f))
    (def (flush-span! end-pos)
      (when (fx> end-pos cur-st)
        (set! spans (cons (vector cur-lv cur-st end-pos) spans))
        (set! cur-st end-pos)))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((eol  (let find-nl ((j i))
                       (if (or (fx>= j n) (char=? (string-ref org-body j) #\newline))
                         j (find-nl (fx+ j 1)))))
               (nxt  (if (fx< eol n) (fx+ eol 1) n))
               (line (substring org-body i eol))
               (hlv  (if (or in-src? in-drw?) 0 (%org-headline-level line))))
          (cond
            ((and (not in-src?) (%str-prefix-ci? line "#+BEGIN_SRC"))
             (set! in-src? #t) (lp nxt))
            ((and in-src? (%str-prefix-ci? line "#+END_SRC"))
             (set! in-src? #f) (lp nxt))
            ((and (not in-src?) (not in-drw?) (%str-prefix-ci? line ":PROPERTIES:"))
             (set! in-drw? #t) (lp nxt))
            ((and in-drw? (%str-prefix-ci? line ":END:"))
             (set! in-drw? #f) (lp nxt))
            ((fx> hlv 0)
             ;; Avoid splitting a tiny `#+TITLE:` preamble (`cur-lv = 0`, `< 256B`) away from the first `* ` headline!
             (when (and (fx> i cur-st) (or (fx> cur-lv 0) (pair? spans) (fx>= (fx- i cur-st) 256)))
               (flush-span! i))
             (set! cur-lv hlv) (lp nxt))
            ((and (not in-src?) (not in-drw?) (%line-blank? line)
                  (fx>= (fx- nxt cur-st) (if (fx> cur-lv 0) 1536 48)))
             (flush-span! nxt) (set! cur-lv 0) (lp nxt))
            (else (lp nxt))))))
    (flush-span! n)
    (let* ((ord  (reverse spans))
           (root (make-org-root-layer pre-turns org-role org-body))
           (base-prefix-turns (append pre-turns (list (cons org-role org-body)))))
      (let compose ((xs ord) (idx 0) (cur-layer root))
        (if (pair? xs)
          (let* ((v  (car xs))
                 (lv (:- (vector-ref v 0) :fixnum))
                 (cs (:- (vector-ref v 1) :fixnum))
                 (ce (:- (vector-ref v 2) :fixnum)))
            (compose (cdr xs)
                     (fx+ idx 1)
                     (make-org-block-layer cur-layer idx lv cs ce)))
          ;; Stack subsequent multi-turn `(assistant, user)` Evolution delta turns as child C4 layers!
          (let stack-turns ((rem post-turns) (t-idx idx) (acc-turns base-prefix-turns) (cur cur-layer))
            (cond
              ((null? rem) cur)
              ((and (pair? (cdr rem))
                    (string=? (:- (caar rem) :string) "assistant"))
               (let* ((t-a (car rem))
                      (t-u (cadr rem))
                      (nxt-turns (append acc-turns (list t-a t-u)))
                      (txt (string-append (:- (cdr t-a) :string) "\n" (:- (cdr t-u) :string))))
                 (stack-turns (cddr rem) (fx+ t-idx 1) nxt-turns
                              (make-org-turn-layer cur t-idx txt nxt-turns))))
              (else
               (let* ((t1 (car rem))
                      (nxt-turns (append acc-turns (list t1)))
                      (txt (:- (cdr t1) :string)))
                 (stack-turns (cdr rem) (fx+ t-idx 1) nxt-turns
                              (make-org-turn-layer cur t-idx txt nxt-turns)))))))))))

;; Pure C4 Precedence-List Checkpoint Selector (owned by `Runtime.InferenceContext`):
;; selects up to `max-k` (`<= 4`) strategic POO Object Layers before the final layer,
;; ALWAYS anchoring Layer 0 (shared cross-operator Stratum-0 domain anchor) and
;; Layer `n-2` (deepest completed round before the active tail) when `n > max-k`!
(def (org-layer-select-checkpoints
       top-layer
       (max-k : :fixnum := +org-c4-max-checkpoints-per-doc+)) => :list
  (let* ((layers (org-layer-precedence-chain top-layer))
         (n      (length layers)))
    (if (or (fx<= n 1) (fx<= max-k 0))
      '()
      (let ((avail (fx- n 1)))
        (if (fx<= avail max-k)
          (let lp ((xs layers) (k avail) (acc '()))
            (if (or (fx<= k 0) (null? xs)) (reverse acc) (lp (cdr xs) (fx- k 1) (cons (car xs) acc))))
          (let ((vec (list->vector layers))
                (out '()))
            ;; Always anchor index 0 (Stratum-0 shared domain anchor) & index `avail - 1` (deepest prefix)!
            (do ((j 0 (fx+ j 1))) ((fx>= j max-k))
              (let* ((idx (cond
                            ((fx= j 0) 0)
                            ((fx= j (fx- max-k 1)) (fx- avail 1))
                            (else (fxmax 1 (fxmin (fx- avail 2)
                                                  (fxquotient (fx* j (fx- avail 1)) (fx- max-k 1)))))))
                     (lay (vector-ref vec idx)))
                (unless (and (pair? out) (eq? (car out) lay))
                  (set! out (cons lay out)))))
            (reverse out)))))))

;; Pure C4 layer-hit ratio estimator `(values hit-layers total-layers)` for telemetry.
(def (org-layer-estimate-hit-layers (env : ics-resolved-turn-envelope) (saved-toks : :fixnum) (total-toks : :fixnum))
  (if (or (not (ics-resolved-turn-envelope? env))
          (not (ics-resolved-turn-envelope-has-org-c4-layers? env))
          (fx<= total-toks 0))
    (values 0 0)
    (let* ((top    (ics-resolved-turn-envelope-top-org-layer env))
           (layers (org-layer-precedence-chain top))
           (n-lays (length layers)))
      (if (fx<= saved-toks 0)
        (values 0 n-lays)
        (let* ((pre-bytes  (string-length (%env-encode-turns-wire (:- (.@ top pre-turns) :list))))
               (full-bytes (fxmax 1 (fx+ pre-bytes (:- (.@ top byte-end) :fixnum))))
               (hit-bytes  (fxquotient (fx* saved-toks full-bytes) total-toks))
               (cnt        (let lp ((xs layers) (c 0))
                             (if (null? xs) c
                               (if (fx<= (fx+ pre-bytes (:- (.@ (car xs) byte-end) :fixnum))
                                         (fx+ hit-bytes 24))
                                 (lp (cdr xs) (fx+ c 1))
                                 c)))))
          (values (fxmin n-lays cnt) n-lays))))))

;; O(1) structural guard for explicit `:EMUU_PREFIX_LEVEL:` hierarchical boundaries.
(def (%fast-has-prefix-level? (s : :string)) => :boolean
  (let ((p (str-find-sub s ":EMUU_PREFIX_LEVEL:")))
    (and (fixnum? p) (fx>= p 0))))

(def (%turn-has-org-headline? (body : :string)) => :boolean
  (or (and (fx>= (string-length body) 2) (string=? (substring body 0 2) "* "))
      (let ((p (str-find-sub body "\n* "))) (and (fixnum? p) (fx>= p 0)))))

;; Semantic multi-Org-turn selection:
;; When BOTH the `system` turn (e.g. a `$LAB` Org reader contract with `:EMUU_STRATUM: 0`)
;; AND a non-`system` turn (e.g. a `user` Org-Fold memory context with `:EMUU_STRATUM:` and
;; `:EMUU_PREFIX_LEVEL:`) are Org documents, select the non-`system` structured memory turn
;; so `pre-turns` carries the full system contract and `canonical-prefix-boundaries` captures
;; the complete `(system + Stratum-0 Anchor + Stratum-1 canonical prefix)` span!
;; Precedence:
;;   1. Last non-`system` turn containing BOTH `:EMUU_STRATUM:` and `:EMUU_PREFIX_LEVEL:`
;;   2. Last non-`system` turn containing `:EMUU_STRATUM:`
;;   3. First `system` turn containing `:EMUU_STRATUM:`
;;   4. First non-`system` turn containing Org headlines (`* `)
;;   5. First `system` turn containing Org headlines (`* `)
(def (%select-primary-org-turn-index (turns : :list)) => :fixnum
  (let ((u-cpfx -1) (u-str -1) (s-str -1) (u-hdr -1) (s-hdr -1))
    (let lp ((xs turns) (i 0))
      (when (pair? xs)
        (let* ((role (if (string? (caar xs)) (:- (caar xs) :string) ""))
               (body (if (string? (cdar xs)) (:- (cdar xs) :string) ""))
               (sys? (string-ci=? role "system"))
               (str? (ics-envelope-fast-has-org-strata? body))
               (cp?  (and str? (%fast-has-prefix-level? body)))
               (hdr? (or str? (%turn-has-org-headline? body))))
          (if sys?
            (begin
              (when (and str? (fx< s-str 0)) (set! s-str i))
              (when (and hdr? (fx< s-hdr 0)) (set! s-hdr i)))
            (begin
              (when cp? (set! u-cpfx i))
              (when str? (set! u-str i))
              (when (and hdr? (fx< u-hdr 0)) (set! u-hdr i)))))
        (lp (cdr xs) (fx+ i 1))))
    (cond
      ((fx>= u-cpfx 0) u-cpfx)
      ((fx>= u-str  0) u-str)
      ((fx>= s-str  0) s-str)
      ((fx>= u-hdr  0) u-hdr)
      (else s-hdr))))

;; Build an `ics-resolved-turn-envelope` from live chat `turns-str`.
;; Fast-paths in O(1) when neither `:EMUU_STRATUM:` nor Org headlines `* ` are present.
(def (ics-build-structural-turn-envelope (turns-str : :string)) => ics-resolved-turn-envelope
  (let ((has-str? (ics-envelope-fast-has-org-strata? turns-str))
        (has-hdr? (ics-envelope-fast-has-org-headlines? turns-str)))
    (if (and (not has-str?) (not has-hdr?))
      (%make-empty-envelope turns-str)
      (with-catch
        (lambda (_e) (%make-empty-envelope turns-str))
        (lambda ()
          (let* ((turns (%parse-turns-wire turns-str))
                 (nt    (length turns))
                 (org-idx (%select-primary-org-turn-index turns)))
            (if (fx< org-idx 0)
              (%make-empty-envelope turns-str)
              (let* ((org-turn  (list-ref turns org-idx))
                     (org-role  (car org-turn))
                     (org-body  (cdr org-turn))
                     (pre-turns  (let lp ((xs turns) (i 0) (acc '()))
                                   (if (or (null? xs) (fx>= i org-idx)) (reverse acc)
                                     (lp (cdr xs) (fx+ i 1) (cons (car xs) acc)))))
                     (post-turns (let lp ((xs turns) (i 0))
                                   (cond ((null? xs) '())
                                         ((fx<= i org-idx) (lp (cdr xs) (fx+ i 1)))
                                         (else xs))))
                     (top-layer  (ics-build-org-c4-layer org-body pre-turns org-role post-turns))
                     (layers    (org-layer-precedence-chain top-layer))
                     (has-c4?   (fx>= (length layers) 2))
                     (single?   (fx= org-idx (fx- nt 1)))
                     (dom-str   "worker-chat")
                     (dtag      (%env-tenant-tag dom-str)))
                (if (not has-str?)
                  (let* ((l0      (and (pair? layers) (car layers)))
                         (adig    (if l0 (:- (.@ l0 layer-digest) :string) ""))
                         (awire   (if l0 (:- (.@ l0 prefix-wire) :string) ""))
                         (anc-est (fxmax 32 (epistemic-estimate-calibrated-bpe-tokens awire))))
                    (make-ics-resolved-turn-envelope
                      #f has-c4? single? turns-str #f adig '() '() '() #f '() '()
                      'strict-bit-zero-ulp dom-str dtag awire "" (list (cons 0 anc-est)) top-layer adig '()))
                  (let* ((scanned (org-scan-projection-document org-body))
                         (specs   (ics-extract-org-element-sections-from-scanned scanned "live-turn.org")))
                    (if (null? specs)
                      (make-ics-resolved-turn-envelope
                        #f has-c4? single? turns-str #f "" '() '() '() #f '() '()
                        'strict-bit-zero-ulp dom-str dtag "" "" '() top-layer
                        (if (pair? layers) (:- (.@ (car layers) layer-digest) :string) "") '())
                      (let-values (((anchor siblings _ephemerals) (%env-partition-sections specs)))
                        (if (not anchor)
                          (make-ics-resolved-turn-envelope
                            #f has-c4? single? turns-str #f "" '() '() '() #f '() '()
                            'strict-bit-zero-ulp dom-str dtag "" "" '() top-layer
                            (if (pair? layers) (:- (.@ (car layers) layer-digest) :string) "") '())
                          (let* ((anc-id     (ics-org-element-section-spec-id anchor))
                                 (anc-dig    (ics-org-element-section-spec-content-digest anchor))
                                 (anc-raw    (ics-org-element-section-spec-raw-text anchor))
                                 (anc-bend   (ics-org-element-section-spec-byte-end anchor))
                                 (last-bend  (let lp ((xs (cons anchor siblings)) (mx anc-bend))
                                               (if (null? xs) mx
                                                 (lp (cdr xs) (fxmax mx (ics-org-element-section-spec-byte-end (car xs)))))))
                                 (anc-wire   (%env-encode-turns-wire
                                               (append pre-turns
                                                       (list (cons org-role (%env-utf8-slice-prefix org-body anc-bend))))))
                                 (end-wire   (%env-encode-turns-wire
                                               (append pre-turns
                                                       (list (cons org-role (%env-utf8-slice-prefix org-body last-bend))))))
                                 (canon      (if (fx>= (length siblings) 2)
                                               (ics-envelope-canonical-sort-specs siblings)
                                               siblings))
                                 (reord?     (and (fx>= (length siblings) 2)
                                                  (not (equal? (map ics-org-element-section-spec-id siblings)
                                                               (map ics-org-element-section-spec-id canon)))))
                                 (edges      (ics-envelope-after-edges specs))
                                 (pic-ids    (ics-envelope-pic-orthogonal-ids anc-id siblings))
                                 (vt-str     (%env-extract-drawer-prop anc-raw "EMUU_VERIFY_TRACK"))
                                 (vtrack     (if (and (string? vt-str) (string=? vt-str "measure-conserving-splice"))
                                               'measure-conserving-splice
                                               'strict-bit-zero-ulp))
                                 (dom-str2   (or (%env-extract-drawer-prop anc-raw "TENANT_DOMAIN") "worker-chat"))
                                 (dtag2      (%env-tenant-tag dom-str2))
                                 (pre-dig    (if (pair? pre-turns)
                                               (number->string (c4-fnv1a-64-string (%env-encode-turns-wire pre-turns)) 16)
                                               "0"))
                                 ;; Arbitrary-Depth Hierarchical Canonical Prefix Cascade:
                                 ;; Collect contiguous non-decreasing `:EMUU_PREFIX_LEVEL: <n>` (`n >= 1`)
                                 ;; Stratum-1 sections and emit Merkle-chained `(level chain-digest prefix-wire)`
                                 ;; boundaries cryptographically bound to `pre-turns` (`system` contract!) + `anc-dig`.
                                 (cpfx-bounds
                                  (let lp ((xs siblings) (cur-lvl 0) (cur-digs '()) (cur-bend anc-bend)
                                           (prev-chain (string-append (number->string dtag2) "|" pre-dig "|" anc-dig))
                                           (acc '()))
                                    (def (flush-level lvl digs bend pchain out)
                                      (if (or (fx<= lvl 0) (null? digs) (fx<= bend anc-bend))
                                        (values pchain out)
                                        (let* ((cdig  (number->string
                                                        (c4-fnv1a-64-string
                                                          (string-append
                                                            "cpfx|" pchain "|" (number->string lvl) "|"
                                                            (string-join (reverse digs) "|")))
                                                        16))
                                               (pwire (%env-encode-turns-wire
                                                        (append pre-turns
                                                                (list (cons org-role (%env-utf8-slice-prefix org-body bend)))))))
                                          (values cdig (cons (list lvl cdig pwire) out)))))
                                    (if (null? xs)
                                      (let-values (((_pc fin) (flush-level cur-lvl cur-digs cur-bend prev-chain acc)))
                                        (reverse fin))
                                      (let* ((s    (car xs))
                                             (pl-s (%env-extract-drawer-prop
                                                     (ics-org-element-section-spec-raw-text s)
                                                     "EMUU_PREFIX_LEVEL"))
                                             (pl-n (and (string? pl-s) (string->number pl-s)))
                                             (lvl  (if (and (fixnum? pl-n) (fx>= pl-n 1)) pl-n 0)))
                                        (cond
                                          ((or (fx<= lvl 0) (fx< lvl cur-lvl))
                                           ;; Ephemeral delta section reached: flush active prefix level and stop!
                                           (let-values (((_pc fin) (flush-level cur-lvl cur-digs cur-bend prev-chain acc)))
                                             (reverse fin)))
                                          ((fx= lvl cur-lvl)
                                           (lp (cdr xs) cur-lvl
                                               (cons (ics-org-element-section-spec-content-digest s) cur-digs)
                                               (fxmax cur-bend (ics-org-element-section-spec-byte-end s))
                                               prev-chain acc))
                                          (else
                                           (let-values (((next-chain next-acc)
                                                         (flush-level cur-lvl cur-digs cur-bend prev-chain acc)))
                                             (lp (cdr xs) lvl
                                                 (list (ics-org-element-section-spec-content-digest s))
                                                 (fxmax cur-bend (ics-org-element-section-spec-byte-end s))
                                                 next-chain next-acc))))))))
                                 (deep-b     (and (pair? cpfx-bounds) (car (reverse cpfx-bounds))))
                                 (deep-wire  (if deep-b (caddr deep-b) anc-wire))
                                 (deep-dig   (if deep-b (cadr deep-b) ""))
                                 (anc-est    (fxmax 32 (epistemic-estimate-calibrated-bpe-tokens deep-wire)))
                                 (spine-sps  (list (cons 0 anc-est)))
                                 (dkey       (cond
                                               ((fx> (string-length deep-dig) 0) deep-dig)
                                               ((pair? siblings) (ics-org-element-section-spec-id (car siblings)))
                                               (else anc-dig))))
                            (make-ics-resolved-turn-envelope
                              #t has-c4? single? turns-str anchor anc-dig specs siblings canon reord?
                              edges pic-ids vtrack dom-str2 dtag2 anc-wire end-wire spine-sps top-layer dkey cpfx-bounds)))))))))))))))
