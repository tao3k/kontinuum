;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Backwards-compatible re-export shim; canonical implementation now lives
;;; inside the standalone `Server.idwr-mesh` Yuanxu module.
(import :tao3k/kontinuum/server/idwr-mesh/epoch-burst-decoder)
(export (import: :tao3k/kontinuum/server/idwr-mesh/epoch-burst-decoder))
