-- Grindhub-Stil für Grindkeep
-- Grindkeep hat seit 1.14.0 nur noch sein eigenes Aussehen („Glut“). Der
-- gemeinsame Schalter lässt es deshalb in Ruhe. Angemeldet bleibt es,
-- damit die Auswahl für die anderen Addons weiter unverändert läuft.
local GS = _G.GrindhubStil
if not GS then return end
GS:Register("Grindkeep", function() end)
