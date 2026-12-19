// Route-specific deployment controls; absent flags preserve the current admin-only installation.
export function tournamentRuntimeRouteAllowed(pathname:string,publication:boolean,predictions:boolean):boolean {
  if(pathname==='/plato-land-tournament-engine/adaptive-tournament')return true;
  if(pathname==='/plato-land-tournament-engine/published-tournaments'||pathname==='/plato-land-tournament-engine/tournament-announcements')return publication;
  if(pathname==='/plato-land-tournament-engine/universal-prediction'||pathname==='/plato-land-tournament-engine/universal-prediction-admin')return publication&&predictions;
  return false;
}
