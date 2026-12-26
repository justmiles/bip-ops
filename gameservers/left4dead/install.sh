#!/bin/bash
# Left 4 Dead dedicated server: Steam app 222840, game folder left4dead.
# Uses the shared Source installer (completeness check + platform workaround).
. /gameservers/left4dead/l4d-required.sh
exec /gameservers/_srcds/srcds-install.sh 222840 left4dead $L4D_REQUIRED
