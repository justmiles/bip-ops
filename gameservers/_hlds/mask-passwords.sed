# Masks passwords in HLDS console output (sed -E). Used by hlds-start.sh.
# The engine prints remote console packets as they arrive, good or bad:
#   rcon  "SecretRcon123" status
#   L 12/26/2026 - 03:24:55: Bad Rcon: "rcon 12345 "pw" status" from "1.2.3.4:27005"
# The challenge number is optional (empty for some clients).
s/((^|Rcon: ")rcon +([0-9]+ +)?)("[^"]*"|[^ "]+)/\1***/
# A password cvar set over the remote console: ... sv_password newpw
s/((rcon_password|sv_password) +"?)[^" ]+/\1***/g
# A password cvar queried over the remote console echoes its value:
#   "sv_password" is "pw"
s/("(rcon_password|sv_password)" is ")[^"]*/\1***/g
