/** Folder usługi dla testów, które udają w nim rozmowy. Lista pomija rozmowy z folderów tymczasowych, a budowa wydania
 *  (i każdy, kto rozpakuje kod w `/tmp`) testuje właśnie w takim: wtedy ten sam folder pod drugą ścieżką macOS. */
import { existsSync, realpathSync } from "node:fs";
import { isTempDir } from "../core/dock-model";

const ROOT = process.env.MC_DAEMON_ROOT!, again = "/System/Volumes/Data" + realpathSync(ROOT);
export const DAEMON_ROOT = isTempDir(ROOT) && existsSync(again) ? again : ROOT;
