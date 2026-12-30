/* SPDX-License-Identifier: LGPL-2.1-or-later */
#pragma once

#include <cstdio>
#include <functional>
#include <string>
#include "pbd/libpbd_visibility.h"

class XMLTree;

namespace PBD {
/** Supply a borrowed binary stream to the writer. Replace path only if
 * the writer returns true and the stream closes without errors. */
LIBPBD_API bool atomic_write (std::string const& path, int mode, std::function<bool (FILE*)> const& writer);

/** Replace a small, uncompressed UTF-8 settings file only after a complete write. */
LIBPBD_API bool write_xml_config (XMLTree const&, std::string const& path);
}
