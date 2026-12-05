;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO-lowered AOT Model Weight Binding Table Compiler & Wire Packer
;;; (`models/profile/binding-core.ss`):
;;;   Strictly concrete v0.19 types (ZERO `Any` / `:t`) so this
;;;   module compiles cleanly into both AOT True-SMP `kontinuum-serve` and
;;;   host Yuanxu Gerbil.
;;;
;;;   Exact Scheme mirror of `csrc/include/kont_weight_binding.h` and
;;;   `csrc/core/weight_binding.c` (Lean 4 Theorems 1 & 6; Quint M5).

(export (struct-out weight-binding-entry)
        (struct-out compiled-weight-binding-table)
        +wbt-magic+
        +wbt-version+
        +wbt-max-entries+
        +wbt-pat-max+
        +wbt-wire-entry-size+
        +wbt-meta-rope-neox+
        +wbt-meta-ssm-q-inv-sqrt+
        +wbt-meta-force-q-gate+
        +wbt-meta-explicit-rope+
        +wbt-meta-explicit-ssm-qs+
        +wbt-meta-ffn-geglu+
        +wbt-meta-attn-k-eq-v+
        +wbt-meta-embed-sqrt-h+
        +wrole-post-attn-norm+
        +wrole-post-ffn-norm+
        +wrole-attn-v-norm+
        +wrole-moe-gate-up+
        +wrole-count+
        +wflag-required+
        +wflag-optional+
        +wflag-tie-embed+
        +wflag-force-f32+
        +wflag-vector+
        +wflag-alias+
        +all-weight-roles+
        +all-layer-filters+
        +all-weight-transforms+
        weight-role->id
        id->weight-role
        layer-filter->id
        id->layer-filter
        weight-transform->id
        id->weight-transform
        weight-binding-pattern-safe?
        required-roles-for-topology
        weight-binding-entries-digest-fnv64
        pack-weight-binding-entries-u8
        compile-weight-binding-table
        validate-compiled-weight-binding-table
        override-weight-binding-entries
        compiled-weight-binding-table->sexpr
        +global-weight-bindings+
        +common-layer-weight-bindings+
        +gqa-weight-bindings+
        +mla-weight-bindings+
        +ssm-deltanet-weight-bindings+
        +dense-ffn-weight-bindings+
        +sparse-moe-weight-bindings+
        +universal-default-weight-bindings+
        +hc-qsa-ple-weight-bindings+)

(def +wbt-magic+           #x4B574254)
(def +wbt-version+         1)
(def +wbt-max-entries+     128)
(def +wbt-pat-max+         96)
(def +wbt-wire-entry-size+ 200)

(def +wbt-meta-rope-neox+       1)
(def +wbt-meta-ssm-q-inv-sqrt+  2)
(def +wbt-meta-force-q-gate+    4)
(def +wbt-meta-explicit-rope+   8)
(def +wbt-meta-explicit-ssm-qs+ 16)
(def +wbt-meta-ffn-geglu+       32)
(def +wbt-meta-attn-k-eq-v+     64)
(def +wbt-meta-embed-sqrt-h+    128)

(def +wrole-post-attn-norm+     66)
(def +wrole-post-ffn-norm+      67)
(def +wrole-attn-v-norm+        68)
(def +wrole-moe-gate-up+        69)
(def +wrole-count+              70)

(def +wflag-required+  1)
(def +wflag-optional+  2)
(def +wflag-tie-embed+ 4)
(def +wflag-force-f32+ 8)
(def +wflag-vector+    16)
(def +wflag-alias+     32)

(def +fnv64-offset+ #xCBF29CE484222325)
(def +fnv64-prime+  #x100000001B3)
(def +u64-mask+     #xFFFFFFFFFFFFFFFF)

(defstruct weight-binding-entry
  ((role         : :symbol)
   (layer-filter : :symbol)
   (transform    : :symbol)
   (flags        : :fixnum)
   (gguf-pat     : :string)
   (st-pat       : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#weight-binding-entry)

(defstruct compiled-weight-binding-table
  ((profile-id     : :symbol)
   (attention-kind : :symbol)
   (ffn-kind       : :symbol)
   (state-kind     : :symbol)
   (generation     : :fixnum)
   (meta-flags     : :fixnum)
   (entries        : :list)
   (digest-fnv64   : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#compiled-weight-binding-table)

(def +weight-role-alist+
  '((tok-embed       . 0)
    (rms-final       . 1)
    (lm-head         . 2)
    (mtp-fc          . 3)
    (mtp-norm-emb    . 4)
    (mtp-norm-hid    . 5)
    (mtp-norm-final  . 6)
    (rms-att         . 7)
    (rms-ffn         . 8)
    (attn-o          . 9)
    (attn-q          . 10)
    (attn-k          . 11)
    (attn-v          . 12)
    (attn-bq         . 13)
    (attn-bk         . 14)
    (attn-bv         . 15)
    (attn-q-norm     . 16)
    (attn-k-norm     . 17)
    (mla-q           . 18)
    (mla-kv-a        . 19)
    (mla-kv-a-norm   . 20)
    (mla-k-rope      . 21)
    (mla-k-b         . 22)
    (mla-v-b         . 23)
    (mla-kv-b-merged . 24)
    (mla-kv-a-merged . 25)
    (ssm-out         . 26)
    (ssm-qkv         . 27)
    (ssm-q           . 28)
    (ssm-k           . 29)
    (ssm-v           . 30)
    (ssm-z           . 31)
    (ssm-a           . 32)
    (ssm-b           . 33)
    (ssm-conv1d      . 34)
    (ssm-a-bias      . 35)
    (ssm-a-scale     . 36)
    (ssm-norm        . 37)
    (ffn-gate        . 38)
    (ffn-up          . 39)
    (ffn-down        . 40)
    (moe-router      . 41)
    (moe-router-bias . 42)
    (moe-gate        . 43)
    (moe-up          . 44)
    (moe-down        . 45)
    (moe-sh-gate     . 46)
    (moe-sh-up       . 47)
    (moe-sh-down     . 48)
    (hc-attn-norm    . 49)
    (hc-attn-down    . 50)
    (hc-attn-up      . 51)
    (hc-attn-inject  . 52)
    (hc-mlp-norm     . 53)
    (hc-mlp-down     . 54)
    (hc-mlp-up       . 55)
    (hc-mlp-inject   . 56)
    (hc-final-norm   . 57)
    (hc-final-down   . 58)
    (hc-final-up     . 59)
    (qsa-index-qk    . 60)
    (qsa-index-q-ln  . 61)
    (qsa-index-k-ln  . 62)
    (ple-table       . 63)
    (ple-proj        . 64)
    (moe-sh-gate-sc  . 65)
    (post-attn-norm  . 66)
    (post-ffn-norm   . 67)
    (attn-v-norm     . 68)
    (moe-gate-up     . 69)))

(def +layer-filter-alist+
  '((global        . 0)
    (all-layers    . 1)
    (gqa-only      . 2)
    (mla-only      . 3)
    (ssm-only      . 4)
    (moe-only      . 5)
    (dense-ffn-only . 6)))

(def +weight-transform-alist+
  '((identity                . 0)
    (split-q-gate            . 1)
    (gdn-v-grouped-to-tiled  . 2)
    (merged-kva-split        . 3)
    (merged-kvb-split        . 4)
    (concat-qkv-parts        . 5)
    (expert-3d-or-per-exp    . 6)
    (fp8-block-scale-pair    . 7)
    (mxfp4-block-scale-pair  . 8)))

(def +all-weight-roles+      (map car +weight-role-alist+))
(def +all-layer-filters+     (map car +layer-filter-alist+))
(def +all-weight-transforms+ (map car +weight-transform-alist+))

(def (weight-role->id (sym : :symbol)) => :fixnum
  (let ((p (assq sym +weight-role-alist+)))
    (if p (cdr p) -1)))

(def (id->weight-role (id : :fixnum)) => :symbol
  (let lp ((xs +weight-role-alist+))
    (cond
     ((null? xs) 'unknown)
     ((fx= (cdar xs) id) (caar xs))
     (else (lp (cdr xs))))))

(def (layer-filter->id (sym : :symbol)) => :fixnum
  (let ((p (assq sym +layer-filter-alist+)))
    (if p (cdr p) -1)))

(def (id->layer-filter (id : :fixnum)) => :symbol
  (let lp ((xs +layer-filter-alist+))
    (cond
     ((null? xs) 'unknown)
     ((fx= (cdar xs) id) (caar xs))
     (else (lp (cdr xs))))))

(def (weight-transform->id (sym : :symbol)) => :fixnum
  (let ((p (assq sym +weight-transform-alist+)))
    (if p (cdr p) -1)))

(def (id->weight-transform (id : :fixnum)) => :symbol
  (let lp ((xs +weight-transform-alist+))
    (cond
     ((null? xs) 'unknown)
     ((fx= (cdar xs) id) (caar xs))
     (else (lp (cdr xs))))))

;; Exact mirror of C11 `kont_weight_binding_pattern_safe`.
(def (weight-binding-pattern-safe? (pat : :string) (max-placeholders : :fixnum)) => :boolean
  (let ((len (string-length pat)))
    (if (fx>= len +wbt-pat-max+)
      #f
      (let lp ((i 0) (n-ph 0))
        (if (fx>= i len)
          #t
          (let* ((ch (string-ref pat i))
                 (code (char->integer ch)))
            (cond
             ((or (fx< code 32) (fx>= code 127)) #f)
             ((or (char=? ch #\/) (char=? ch #\\)) #f)
             ((and (char=? ch #\.) (fx< (fx+ i 1) len) (char=? (string-ref pat (fx+ i 1)) #\.)) #f)
             ((char=? ch #\%)
              (if (and (fx< (fx+ i 1) len)
                       (char=? (string-ref pat (fx+ i 1)) #\u)
                       (fx< n-ph max-placeholders))
                (lp (fx+ i 2) (fx+ n-ph 1))
                #f))
             (else (lp (fx+ i 1) n-ph)))))))))

;; Exact mirror of C11 `kont_weight_binding_digest_fnv64`.
(def (fnv64-byte (h : :integer) (b : :fixnum)) => :integer
  (bitwise-and (* (bitwise-xor h (fxand b #xFF)) +fnv64-prime+) +u64-mask+))

(def (fnv64-u16 (h : :integer) (v : :fixnum)) => :integer
  (fnv64-byte (fnv64-byte h (fxand v #xFF)) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (fnv64-u32 (h : :integer) (v : :fixnum)) => :integer
  (let* ((h1 (fnv64-byte h (fxand v #xFF)))
         (h2 (fnv64-byte h1 (fxand (fxarithmetic-shift-right v 8) #xFF)))
         (h3 (fnv64-byte h2 (fxand (fxarithmetic-shift-right v 16) #xFF))))
    (fnv64-byte h3 (fxand (fxarithmetic-shift-right v 24) #xFF))))

(def (fnv64-cstr (h : :integer) (s : :string)) => :integer
  (let ((len (string-length s)))
    (let lp ((i 0) (acc h))
      (if (fx>= i len)
        (fnv64-byte acc 0)
        (lp (fx+ i 1) (fnv64-byte acc (char->integer (string-ref s i))))))))

(def (weight-binding-entries-digest-fnv64 (entries : :list) (meta-flags : :fixnum)) => :integer
  (let* ((n (length entries))
         (h0 (fnv64-u32 (fnv64-u32 (fnv64-u32 (fnv64-u32 +fnv64-offset+ +wbt-magic+) +wbt-version+) n) meta-flags)))
    (let lp ((xs entries) (h h0))
      (if (null? xs)
        (if (= h 0) 1 h)
        (let ((e (car xs)))
          (using (be e :- weight-binding-entry)
            (let* ((rid (weight-role->id be.role))
                   (fid (layer-filter->id be.layer-filter))
                   (tid (weight-transform->id be.transform))
                   (h1 (fnv64-u16 h (if (fx< rid 0) 0 rid)))
                   (h2 (fnv64-byte h1 (if (fx< fid 0) 0 fid)))
                   (h3 (fnv64-byte h2 (if (fx< tid 0) 0 tid)))
                   (h4 (fnv64-byte h3 be.flags))
                   (h5 (fnv64-cstr h4 be.gguf-pat))
                   (h6 (fnv64-cstr h5 be.st-pat)))
              (lp (cdr xs) h6))))))))

;; Wire-pack entries into a flat u8vector (200 bytes/entry) matching `kont_weight_binding_install_u8`.
(def (pack-weight-binding-entries-u8 (entries : :list)) => :u8vector
  (let* ((n (length entries))
         (buf (make-u8vector (fx* n +wbt-wire-entry-size+) 0)))
    (let lp ((xs entries) (idx 0))
      (if (null? xs)
        buf
        (let ((e (car xs))
              (base (fx* idx +wbt-wire-entry-size+)))
          (using (be e :- weight-binding-entry)
            (let ((rid (weight-role->id be.role))
                  (fid (layer-filter->id be.layer-filter))
                  (tid (weight-transform->id be.transform)))
              (u8vector-set! buf base       (fxand rid #xFF))
              (u8vector-set! buf (fx+ base 1) (fxand (fxarithmetic-shift-right rid 8) #xFF))
              (u8vector-set! buf (fx+ base 2) (fxand fid #xFF))
              (u8vector-set! buf (fx+ base 3) (fxand tid #xFF))
              (u8vector-set! buf (fx+ base 4) (fxand be.flags #xFF))
              (let ((gl (fxmin (string-length be.gguf-pat) (fx- +wbt-pat-max+ 1))))
                (let glp ((j 0))
                  (when (fx< j gl)
                    (u8vector-set! buf (fx+ base 8 j) (char->integer (string-ref be.gguf-pat j)))
                    (glp (fx+ j 1)))))
              (let ((sl (fxmin (string-length be.st-pat) (fx- +wbt-pat-max+ 1))))
                (let slp ((j 0))
                  (when (fx< j sl)
                    (u8vector-set! buf (fx+ base 8 +wbt-pat-max+ j) (char->integer (string-ref be.st-pat j)))
                    (slp (fx+ j 1)))))))
          (lp (cdr xs) (fx+ idx 1)))))))

;; Required canonical roles per orthogonal `(attention-kind, ffn-kind, state-kind)` (Quint M5).
(def (required-roles-for-topology (attention-kind : :symbol)
                                  (ffn-kind : :symbol)
                                  (state-kind : :symbol)) => :list
  (let* ((base '(tok-embed rms-final rms-att rms-ffn))
         (attn-roles
           (cond
            ((or (eq? attention-kind 'mla) (eq? attention-kind 'sparse-mla) (eq? state-kind 'mla-latent))
             '(attn-o mla-q mla-kv-a mla-kv-a-norm mla-k-rope))
            ((or (eq? attention-kind 'hybrid-deltanet) (eq? state-kind 'ssm-snapshot))
             '(attn-o attn-q attn-k attn-v ssm-out ssm-qkv ssm-z ssm-a ssm-b ssm-conv1d ssm-a-bias ssm-norm))
            ((eq? attention-kind 'deltanet)
             '(ssm-out ssm-qkv ssm-z ssm-a ssm-b ssm-conv1d ssm-a-bias ssm-norm))
            (else
             '(attn-o attn-q attn-k attn-v))))
         (ffn-roles
           (if (eq? ffn-kind 'sparse-moe)
             '(moe-router moe-gate moe-up moe-down)
             '(ffn-gate ffn-up ffn-down))))
    (append base attn-roles ffn-roles)))

(def (has-binding-for-role? (entries : :list) (role : :symbol)) => :boolean
  (let lp ((xs entries))
    (cond
     ((null? xs) #f)
     ((eq? (weight-binding-entry-role (car xs)) role) #t)
     (else (lp (cdr xs))))))

(def (validate-compiled-weight-binding-table (tbl : compiled-weight-binding-table)) => :list
  (using (t tbl :- compiled-weight-binding-table)
    (let* ((errs '())
           (n (length t.entries)))
      (when (or (fx<= n 0) (fx> n +wbt-max-entries+))
        (set! errs (cons (list 'entry-count-out-of-range n) errs)))
      (for-each
        (lambda (e)
          (using (be e :- weight-binding-entry)
            (let* ((rid (weight-role->id be.role))
                   (fid (layer-filter->id be.layer-filter))
                   (tid (weight-transform->id be.transform))
                   (max-ph (if (eq? be.layer-filter 'global)
                             0
                             (if (eq? be.transform 'expert-3d-or-per-exp) 2 1))))
              (when (or (fx< rid 0) (fx>= rid +wrole-count+))
                (set! errs (cons (list 'unknown-role be.role) errs)))
              (when (fx< fid 0)
                (set! errs (cons (list 'unknown-layer-filter be.layer-filter) errs)))
              (when (fx< tid 0)
                (set! errs (cons (list 'unknown-transform be.transform) errs)))
              (when (and (string=? be.gguf-pat "") (string=? be.st-pat ""))
                (set! errs (cons (list 'empty-patterns be.role) errs)))
              (unless (weight-binding-pattern-safe? be.gguf-pat max-ph)
                (set! errs (cons (list 'unsafe-gguf-pattern be.role be.gguf-pat) errs)))
              (unless (weight-binding-pattern-safe? be.st-pat max-ph)
                (set! errs (cons (list 'unsafe-st-pattern be.role be.st-pat) errs))))))
        t.entries)
      (for-each
        (lambda (req-role)
          (unless (has-binding-for-role? t.entries req-role)
            (set! errs (cons (list 'unbound-required-weight-role req-role) errs))))
        (required-roles-for-topology t.attention-kind t.ffn-kind t.state-kind))
      (let ((expected (weight-binding-entries-digest-fnv64 t.entries t.meta-flags)))
        (unless (= expected t.digest-fnv64)
          (set! errs (cons (list 'digest-mismatch t.digest-fnv64 expected) errs))))
      (reverse errs))))

(def (compile-weight-binding-table (profile-id : :symbol)
                                   (attention-kind : :symbol)
                                   (ffn-kind : :symbol)
                                   (state-kind : :symbol)
                                   (entries : :list)
                                   (meta-flags : :fixnum)
                                   (generation : :fixnum)) => compiled-weight-binding-table
  (let* ((digest (weight-binding-entries-digest-fnv64 entries meta-flags))
         (tbl (compiled-weight-binding-table
                profile-id attention-kind ffn-kind state-kind
                generation meta-flags entries digest))
         (errs (validate-compiled-weight-binding-table tbl)))
    (unless (null? errs)
      (error "Invalid compiled model weight-binding table" profile-id errs))
    tbl))

;; Immutable override / priority-alias injection for machine/agent model onboarding.
(def (override-weight-binding-entries (entries : :list)
                                      (role : :symbol)
                                      (new-entry : weight-binding-entry)
                                      (prepend-alias? : :boolean)) => :list
  (if prepend-alias?
    (cons new-entry entries)
    (let lp ((xs entries) (replaced? #f) (acc '()))
      (cond
       ((null? xs)
        (reverse (if replaced? acc (cons new-entry acc))))
       ((and (not replaced?) (eq? (weight-binding-entry-role (car xs)) role))
        (lp (cdr xs) #t (cons new-entry acc)))
       (else
        (lp (cdr xs) replaced? (cons (car xs) acc)))))))

(def (compiled-weight-binding-table->sexpr (tbl : compiled-weight-binding-table)) => :list
  (using (t tbl :- compiled-weight-binding-table)
    `(compiled-weight-binding-table
       (profile-id ,t.profile-id)
       (attention-kind ,t.attention-kind)
       (ffn-kind ,t.ffn-kind)
       (state-kind ,t.state-kind)
       (generation ,t.generation)
       (meta-flags ,t.meta-flags)
       (entry-count ,(length t.entries))
       (digest-fnv64 ,t.digest-fnv64))))

;;; =========================================================================
;;; Canonical Composable Weight Binding Building Blocks (1:1 with `weight_binding.c`)
;;; =========================================================================

(def (wbe (role : :symbol) (flt : :symbol) (tr : :symbol) (flags : :fixnum)
          (gp : :string) (sp : :string)) => weight-binding-entry
  (weight-binding-entry role flt tr flags gp sp))

(def +global-weight-bindings+
  (list
    (wbe 'tok-embed      'global 'identity +wflag-required+
         "token_embd.weight" "model.embed_tokens.weight")
    (wbe 'rms-final      'global 'identity (fxior +wflag-required+ +wflag-vector+)
         "output_norm.weight" "model.norm.weight")
    (wbe 'lm-head        'global 'identity (fxior +wflag-optional+ +wflag-tie-embed+)
         "output.weight" "lm_head.weight")
    (wbe 'mtp-fc         'global 'identity +wflag-optional+
         "mtp.fc.weight" "mtp.fc.weight")
    (wbe 'mtp-norm-emb   'global 'identity (fxior +wflag-optional+ +wflag-vector+)
         "mtp.pre_fc_norm_embedding.weight" "mtp.pre_fc_norm_embedding.weight")
    (wbe 'mtp-norm-hid   'global 'identity (fxior +wflag-optional+ +wflag-vector+)
         "mtp.pre_fc_norm_hidden.weight" "mtp.pre_fc_norm_hidden.weight")
    (wbe 'mtp-norm-final 'global 'identity (fxior +wflag-optional+ +wflag-vector+)
         "mtp.norm.weight" "mtp.norm.weight")))

(def +common-layer-weight-bindings+
  (list
    (wbe 'rms-att 'all-layers 'identity (fxior +wflag-required+ +wflag-vector+)
         "blk.%u.attn_norm.weight" "model.layers.%u.input_layernorm.weight")
    (wbe 'rms-ffn 'all-layers 'identity (fxior +wflag-required+ +wflag-vector+)
         "blk.%u.ffn_norm.weight" "model.layers.%u.post_attention_layernorm.weight")
    (wbe 'rms-ffn 'all-layers 'identity (fxior +wflag-optional+ +wflag-vector+ +wflag-alias+)
         "blk.%u.post_attention_norm.weight" "")
    (wbe 'attn-o  'all-layers 'identity +wflag-required+
         "blk.%u.attn_output.weight" "model.layers.%u.self_attn.o_proj.weight")))

(def +gqa-weight-bindings+
  (list
    (wbe 'attn-q      'gqa-only 'split-q-gate +wflag-required+
         "blk.%u.attn_q.weight" "model.layers.%u.self_attn.q_proj.weight")
    (wbe 'attn-k      'gqa-only 'identity +wflag-required+
         "blk.%u.attn_k.weight" "model.layers.%u.self_attn.k_proj.weight")
    (wbe 'attn-v      'gqa-only 'identity +wflag-required+
         "blk.%u.attn_v.weight" "model.layers.%u.self_attn.v_proj.weight")
    (wbe 'attn-bq     'gqa-only 'identity (fxior +wflag-optional+ +wflag-vector+)
         "blk.%u.attn_q.bias" "model.layers.%u.self_attn.q_proj.bias")
    (wbe 'attn-bk     'gqa-only 'identity (fxior +wflag-optional+ +wflag-vector+)
         "blk.%u.attn_k.bias" "model.layers.%u.self_attn.k_proj.bias")
    (wbe 'attn-bv     'gqa-only 'identity (fxior +wflag-optional+ +wflag-vector+)
         "blk.%u.attn_v.bias" "model.layers.%u.self_attn.v_proj.bias")
    (wbe 'attn-q-norm 'gqa-only 'identity (fxior +wflag-optional+ +wflag-vector+)
         "blk.%u.attn_q_norm.weight" "model.layers.%u.self_attn.q_norm.weight")
    (wbe 'attn-k-norm 'gqa-only 'identity (fxior +wflag-optional+ +wflag-vector+)
         "blk.%u.attn_k_norm.weight" "model.layers.%u.self_attn.k_norm.weight")))

(def +mla-weight-bindings+
  (list
    (wbe 'mla-q           'mla-only 'identity +wflag-required+
         "blk.%u.attn_q.weight" "model.layers.%u.self_attn.q_proj.weight")
    (wbe 'mla-kv-a        'mla-only 'identity +wflag-required+
         "blk.%u.attn_kv_a_mqa.weight" "model.layers.%u.self_attn.kv_a_proj.weight")
    (wbe 'mla-kv-a-merged 'mla-only 'merged-kva-split +wflag-optional+
         "" "model.layers.%u.self_attn.kv_a_proj_with_mqa.weight")
    (wbe 'mla-kv-a-norm   'mla-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "blk.%u.attn_kv_a_layernorm.weight" "model.layers.%u.self_attn.kv_a_layernorm.weight")
    (wbe 'mla-k-rope      'mla-only 'identity +wflag-required+
         "blk.%u.attn_k_rope.weight" "model.layers.%u.self_attn.k_rope_proj.weight")
    (wbe 'mla-k-b         'mla-only 'identity +wflag-optional+
         "blk.%u.attn_k_b.weight" "model.layers.%u.self_attn.k_b_proj.weight")
    (wbe 'mla-v-b         'mla-only 'identity +wflag-optional+
         "blk.%u.attn_v_b.weight" "model.layers.%u.self_attn.v_b_proj.weight")
    (wbe 'mla-kv-b-merged 'mla-only 'merged-kvb-split +wflag-optional+
         "blk.%u.attn_kv_b.weight" "model.layers.%u.self_attn.kv_b_proj.weight")))

(def +ssm-deltanet-weight-bindings+
  (list
    (wbe 'ssm-out     'ssm-only 'gdn-v-grouped-to-tiled +wflag-required+
         "blk.%u.attn_output.weight" "model.layers.%u.linear_attn.out_proj.weight")
    (wbe 'ssm-out     'ssm-only 'gdn-v-grouped-to-tiled (fxior +wflag-optional+ +wflag-alias+)
         "blk.%u.ssm_out.weight" "")
    (wbe 'ssm-qkv     'ssm-only 'gdn-v-grouped-to-tiled +wflag-required+
         "blk.%u.ssm_qkv.weight" "model.layers.%u.linear_attn.in_proj_qkv.weight")
    (wbe 'ssm-qkv     'ssm-only 'gdn-v-grouped-to-tiled (fxior +wflag-optional+ +wflag-alias+)
         "blk.%u.attn_qkv.weight" "")
    (wbe 'ssm-q       'ssm-only 'concat-qkv-parts +wflag-optional+
         "" "model.layers.%u.linear_attn.in_proj_q.weight")
    (wbe 'ssm-k       'ssm-only 'concat-qkv-parts +wflag-optional+
         "" "model.layers.%u.linear_attn.in_proj_k.weight")
    (wbe 'ssm-v       'ssm-only 'concat-qkv-parts +wflag-optional+
         "" "model.layers.%u.linear_attn.in_proj_v.weight")
    (wbe 'ssm-z       'ssm-only 'identity +wflag-required+
         "blk.%u.ssm_z.weight" "model.layers.%u.linear_attn.in_proj_z.weight")
    (wbe 'ssm-z       'ssm-only 'identity (fxior +wflag-optional+ +wflag-alias+)
         "blk.%u.attn_gate.weight" "")
    (wbe 'ssm-a       'ssm-only 'identity (fxior +wflag-required+ +wflag-force-f32+)
         "blk.%u.ssm_a.weight" "model.layers.%u.linear_attn.in_proj_a.weight")
    (wbe 'ssm-a       'ssm-only 'identity (fxior +wflag-optional+ +wflag-force-f32+ +wflag-alias+)
         "blk.%u.ssm_alpha.weight" "")
    (wbe 'ssm-b       'ssm-only 'identity (fxior +wflag-required+ +wflag-force-f32+)
         "blk.%u.ssm_b.weight" "model.layers.%u.linear_attn.in_proj_b.weight")
    (wbe 'ssm-b       'ssm-only 'identity (fxior +wflag-optional+ +wflag-force-f32+ +wflag-alias+)
         "blk.%u.ssm_beta.weight" "")
    (wbe 'ssm-conv1d  'ssm-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "blk.%u.ssm_conv1d.weight" "model.layers.%u.linear_attn.conv1d.weight")
    (wbe 'ssm-a-bias  'ssm-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "blk.%u.ssm_a.bias" "model.layers.%u.linear_attn.A_log")
    (wbe 'ssm-a-bias  'ssm-only 'identity (fxior +wflag-optional+ +wflag-vector+ +wflag-alias+)
         "blk.%u.ssm_dt.bias" "model.layers.%u.linear_attn.a_bias")
    (wbe 'ssm-a-scale 'ssm-only 'identity (fxior +wflag-optional+ +wflag-vector+)
         "blk.%u.ssm_a" "")
    (wbe 'ssm-norm    'ssm-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "blk.%u.ssm_norm.weight" "model.layers.%u.linear_attn.norm.weight")))

(def +dense-ffn-weight-bindings+
  (list
    (wbe 'ffn-gate 'dense-ffn-only 'identity +wflag-required+
         "blk.%u.ffn_gate.weight" "model.layers.%u.mlp.gate_proj.weight")
    (wbe 'ffn-up   'dense-ffn-only 'identity +wflag-required+
         "blk.%u.ffn_up.weight" "model.layers.%u.mlp.up_proj.weight")
    (wbe 'ffn-down 'dense-ffn-only 'identity +wflag-required+
         "blk.%u.ffn_down.weight" "model.layers.%u.mlp.down_proj.weight")))

(def +sparse-moe-weight-bindings+
  (list
    (wbe 'moe-router      'moe-only 'identity (fxior +wflag-required+ +wflag-force-f32+)
         "blk.%u.ffn_gate_inp.weight" "model.layers.%u.mlp.gate.weight")
    (wbe 'moe-router-bias 'moe-only 'identity (fxior +wflag-optional+ +wflag-vector+)
         "blk.%u.exp_probs_b.bias" "model.layers.%u.mlp.gate.e_score_correction_bias")
    (wbe 'moe-gate        'moe-only 'expert-3d-or-per-exp +wflag-required+
         "blk.%u.ffn_gate_exps.weight" "model.layers.%u.mlp.experts.gate_proj.weight")
    (wbe 'moe-gate        'moe-only 'expert-3d-or-per-exp (fxior +wflag-optional+ +wflag-alias+)
         "" "model.layers.%u.mlp.experts.%u.gate_proj.weight")
    (wbe 'moe-up          'moe-only 'expert-3d-or-per-exp +wflag-required+
         "blk.%u.ffn_up_exps.weight" "model.layers.%u.mlp.experts.up_proj.weight")
    (wbe 'moe-up          'moe-only 'expert-3d-or-per-exp (fxior +wflag-optional+ +wflag-alias+)
         "" "model.layers.%u.mlp.experts.%u.up_proj.weight")
    (wbe 'moe-down        'moe-only 'expert-3d-or-per-exp +wflag-required+
         "blk.%u.ffn_down_exps.weight" "model.layers.%u.mlp.experts.down_proj.weight")
    (wbe 'moe-down        'moe-only 'expert-3d-or-per-exp (fxior +wflag-optional+ +wflag-alias+)
         "" "model.layers.%u.mlp.experts.%u.down_proj.weight")
    (wbe 'moe-sh-gate     'moe-only 'identity +wflag-optional+
         "blk.%u.ffn_gate_shexp.weight" "model.layers.%u.mlp.shared_experts.gate_proj.weight")
    (wbe 'moe-sh-up       'moe-only 'identity +wflag-optional+
         "blk.%u.ffn_up_shexp.weight" "model.layers.%u.mlp.shared_experts.up_proj.weight")
    (wbe 'moe-sh-down     'moe-only 'identity +wflag-optional+
         "blk.%u.ffn_down_shexp.weight" "model.layers.%u.mlp.shared_experts.down_proj.weight")))

;; Exact 1:1 order & content mirror of C11 `g_default_wbt` in `csrc/core/weight_binding.c`!
(def +universal-default-weight-bindings+
  (append +global-weight-bindings+
          +common-layer-weight-bindings+
          +gqa-weight-bindings+
          +mla-weight-bindings+
          +ssm-deltanet-weight-bindings+
          +dense-ffn-weight-bindings+
          +sparse-moe-weight-bindings+))

;; Declarative 4-stream Hyper-Connections + GDN + QSA + PLE + Gated Sparse-MoE
;; weight bindings (inheritable & overridable by any HC+GDN+QSA+PLE+MoE POO Profile).
(def +hc-qsa-ple-weight-bindings+
  (list
    ;; Global + Final HC mixer + MTP
    (wbe 'tok-embed      'global 'identity +wflag-required+
         "model.embed_tokens.weight" "model.embed_tokens.weight")
    (wbe 'lm-head        'global 'identity (fxior +wflag-optional+ +wflag-tie-embed+)
         "lm_head.weight" "lm_head.weight")
    (wbe 'rms-final      'global 'identity (fxior +wflag-optional+ +wflag-vector+)
         "output_norm.weight" "model.norm.weight")
    (wbe 'hc-final-norm  'global 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.hyper_connection_mixer.hc_norm.weight" "model.hyper_connection_mixer.hc_norm.weight")
    (wbe 'hc-final-down  'global 'identity +wflag-required+
         "model.hyper_connection_mixer.w_down.weight" "model.hyper_connection_mixer.w_down.weight")
    (wbe 'hc-final-up    'global 'identity +wflag-required+
         "model.hyper_connection_mixer.w_up.weight" "model.hyper_connection_mixer.w_up.weight")
    (wbe 'mtp-fc         'global 'identity +wflag-optional+
         "mtp.fc.weight" "mtp.fc.weight")
    (wbe 'mtp-norm-emb   'global 'identity (fxior +wflag-optional+ +wflag-vector+)
         "mtp.norm_emb.weight" "mtp.norm_emb.weight")
    (wbe 'mtp-norm-hid   'global 'identity (fxior +wflag-optional+ +wflag-vector+)
         "mtp.norm_hid.weight" "mtp.norm_hid.weight")
    (wbe 'mtp-norm-final 'global 'identity (fxior +wflag-optional+ +wflag-vector+)
         "mtp.norm.weight" "mtp.norm.weight")
    ;; Per-layer 4-stream HC mixers & common projections
    (wbe 'rms-att        'all-layers 'identity (fxior +wflag-optional+ +wflag-vector+)
         "model.layers.%u.hc_attn_norm.weight" "model.layers.%u.hc_attn_norm.weight")
    (wbe 'rms-ffn        'all-layers 'identity (fxior +wflag-optional+ +wflag-vector+)
         "model.layers.%u.hc_moe_norm.weight" "model.layers.%u.hc_moe_norm.weight")
    (wbe 'hc-attn-norm   'all-layers 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.layers.%u.hc_attn_norm.weight" "model.layers.%u.hc_attn_norm.weight")
    (wbe 'hc-attn-down   'all-layers 'identity +wflag-required+
         "model.layers.%u.hc_attn_down.weight" "model.layers.%u.hc_attn_down.weight")
    (wbe 'hc-attn-up     'all-layers 'identity +wflag-required+
         "model.layers.%u.hc_attn_up.weight" "model.layers.%u.hc_attn_up.weight")
    (wbe 'hc-attn-inject 'all-layers 'identity +wflag-required+
         "model.layers.%u.hc_attn_inject.weight" "model.layers.%u.hc_attn_inject.weight")
    (wbe 'hc-mlp-norm    'all-layers 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.layers.%u.hc_moe_norm.weight" "model.layers.%u.hc_moe_norm.weight")
    (wbe 'hc-mlp-down    'all-layers 'identity +wflag-required+
         "model.layers.%u.hc_moe_down.weight" "model.layers.%u.hc_moe_down.weight")
    (wbe 'hc-mlp-up      'all-layers 'identity +wflag-required+
         "model.layers.%u.hc_moe_up.weight" "model.layers.%u.hc_moe_up.weight")
    (wbe 'hc-mlp-inject  'all-layers 'identity +wflag-required+
         "model.layers.%u.hc_moe_inject.weight" "model.layers.%u.hc_moe_inject.weight")
    (wbe 'attn-o         'all-layers 'identity +wflag-required+
         "model.layers.%u.self_attn.o_proj.weight" "model.layers.%u.self_attn.o_proj.weight")
    ;; QSA sparse attention + compressed-key indexer
    (wbe 'attn-q         'gqa-only 'split-q-gate +wflag-required+
         "model.layers.%u.self_attn.q_proj.weight" "model.layers.%u.self_attn.q_proj.weight")
    (wbe 'attn-k         'gqa-only 'identity +wflag-required+
         "model.layers.%u.self_attn.k_proj.weight" "model.layers.%u.self_attn.k_proj.weight")
    (wbe 'attn-v         'gqa-only 'identity +wflag-required+
         "model.layers.%u.self_attn.v_proj.weight" "model.layers.%u.self_attn.v_proj.weight")
    (wbe 'attn-q-norm    'gqa-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.layers.%u.self_attn.q_norm.weight" "model.layers.%u.self_attn.q_norm.weight")
    (wbe 'attn-k-norm    'gqa-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.layers.%u.self_attn.k_norm.weight" "model.layers.%u.self_attn.k_norm.weight")
    (wbe 'qsa-index-qk   'gqa-only 'identity +wflag-required+
         "model.layers.%u.self_attn.index_qk_proj.weight" "model.layers.%u.self_attn.index_qk_proj.weight")
    (wbe 'qsa-index-q-ln 'gqa-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.layers.%u.self_attn.index_q_ln.weight" "model.layers.%u.self_attn.index_q_ln.weight")
    (wbe 'qsa-index-k-ln 'gqa-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.layers.%u.self_attn.index_k_ln.weight" "model.layers.%u.self_attn.index_k_ln.weight")
    ;; Gated DeltaNet SSM linear-attention layers
    (wbe 'ssm-qkv        'ssm-only 'identity +wflag-required+
         "model.layers.%u.linear_attn.qkv_proj.weight" "model.layers.%u.linear_attn.qkv_proj.weight")
    (wbe 'ssm-conv1d     'ssm-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.layers.%u.linear_attn.conv1d.weight" "model.layers.%u.linear_attn.conv1d.weight")
    (wbe 'ssm-a          'ssm-only 'identity (fxior +wflag-required+ +wflag-force-f32+)
         "model.layers.%u.linear_attn.a_proj.weight" "model.layers.%u.linear_attn.a_proj.weight")
    (wbe 'ssm-b          'ssm-only 'identity (fxior +wflag-required+ +wflag-force-f32+)
         "model.layers.%u.linear_attn.b_proj.weight" "model.layers.%u.linear_attn.b_proj.weight")
    (wbe 'ssm-a-bias     'ssm-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.layers.%u.linear_attn.A_log" "model.layers.%u.linear_attn.A_log")
    (wbe 'ssm-a-scale    'ssm-only 'identity (fxior +wflag-optional+ +wflag-vector+)
         "model.layers.%u.linear_attn.dt_bias" "model.layers.%u.linear_attn.dt_bias")
    (wbe 'ssm-z          'ssm-only 'identity +wflag-required+
         "model.layers.%u.linear_attn.z_proj.weight" "model.layers.%u.linear_attn.z_proj.weight")
    (wbe 'ssm-out        'ssm-only 'identity +wflag-required+
         "model.layers.%u.linear_attn.o_proj.weight" "model.layers.%u.linear_attn.o_proj.weight")
    (wbe 'ssm-norm       'ssm-only 'identity (fxior +wflag-required+ +wflag-vector+)
         "model.layers.%u.linear_attn.norm.weight" "model.layers.%u.linear_attn.norm.weight")
    ;; Per-Layer Embedding (PLE) cold strata & projection
    (wbe 'ple-table      'all-layers 'identity +wflag-optional+
         "layers.%u.ple.table.weight" "model.layers.%u.ple.table.weight")
    (wbe 'ple-table      'all-layers 'identity (fxior +wflag-optional+ +wflag-alias+)
         "model.layers.%u.ple.table.weight" "")
    (wbe 'ple-proj       'all-layers 'identity +wflag-optional+
         "model.layers.%u.ple.proj.weight" "model.layers.%u.ple.proj.weight")
    ;; Sparse MoE + gated shared expert
    (wbe 'moe-router     'moe-only 'identity (fxior +wflag-required+ +wflag-force-f32+)
         "model.layers.%u.mlp.router.weight" "model.layers.%u.mlp.router.weight")
    (wbe 'moe-gate       'moe-only 'expert-3d-or-per-exp +wflag-required+
         "model.layers.%u.mlp.experts.gate_proj.weight" "model.layers.%u.mlp.experts.gate_proj.weight")
    (wbe 'moe-up         'moe-only 'expert-3d-or-per-exp +wflag-required+
         "model.layers.%u.mlp.experts.up_proj.weight" "model.layers.%u.mlp.experts.up_proj.weight")
    (wbe 'moe-down       'moe-only 'expert-3d-or-per-exp +wflag-required+
         "model.layers.%u.mlp.experts.down_proj.weight" "model.layers.%u.mlp.experts.down_proj.weight")
    (wbe 'moe-sh-gate    'moe-only 'identity +wflag-optional+
         "model.layers.%u.mlp.shared_expert.gate_proj.weight" "model.layers.%u.mlp.shared_expert.gate_proj.weight")
    (wbe 'moe-sh-up      'moe-only 'identity +wflag-optional+
         "model.layers.%u.mlp.shared_expert.up_proj.weight" "model.layers.%u.mlp.shared_expert.up_proj.weight")
    (wbe 'moe-sh-down    'moe-only 'identity +wflag-optional+
         "model.layers.%u.mlp.shared_expert.down_proj.weight" "model.layers.%u.mlp.shared_expert.down_proj.weight")
    (wbe 'moe-sh-gate-sc 'moe-only 'identity (fxior +wflag-optional+ +wflag-vector+)
         "model.layers.%u.mlp.shared_expert_gate.weight" "model.layers.%u.mlp.shared_expert_gate.weight")))
