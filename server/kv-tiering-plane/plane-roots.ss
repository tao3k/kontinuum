;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative module-closure root for `Server.kv-tiering-plane` so Yuanxu
;;; automatically projects top-level `server/` KV & lazy-expert roots via
;;; `(.get Server __std-make-spec)` without relocating active files.
(import :tao3k/kontinuum/server/kv-tiering
        :tao3k/kontinuum/server/kv-disk-store
        :tao3k/kontinuum/server/memory-governor
        :tao3k/kontinuum/server/checkpoint-protocol
        :tao3k/kontinuum/server/moe-strata-cache
        :tao3k/kontinuum/server/prompt-prefix-cache
        :tao3k/kontinuum/server/c4-lazy-expert-loader)
(export)
