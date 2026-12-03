# Rôle Créateur (vidéos, captures)

Pour les **créateurs de contenu** de la communauté : filmer et photographier le jeu en préprod sans être
admin. Un compte au rôle Keycloak **`creator`** garde deux outils de développement que les builds coupent
pour tout le monde :

| Touche | Effet |
|---|---|
| **$** (AZERTY) / **]** (QWERTY) | Vol libre (« god mode ») ; molette : vitesse ; clic du milieu : se poser |
| **Alt + T** (maintenu) | La roue d'apparition : rochers, caisses, palettes, composants, outil de minage, camion, vaisseau |
| **F7** | Photo sans l'interface (pour tout le monde) |

- **Pas la partie admin** : ni la catégorie Admin de la roue (remplir les étagères, alarme, mur de poussière),
  ni « stocker du minerai » (des caisses à vendre créées de rien, dans une économie partagée).
- **Local et préprod seulement** : l'interrupteur `creator_tools` de `Globals.ENABLED_DEV_TOOLS` est coupé par
  les builds de production (`build-server-prod.yaml`, client taggé). En local, tout le monde a déjà ces outils.

## Obtenir le rôle

- **Préprod** : un admin donne le rôle de realm `creator` dans la console Keycloak, puis le créateur **se
  reconnecte** (le jeton dure 24 h et porte les rôles du moment où il a été émis).
- **Local** : le compte de test `dev-creator` (mot de passe `dev-creator`), créé par le job de rôles de
  `kubernetes/keycloak-managed/dev`.

## Pour les développeurs

- `AdminRoles` (`scenes/player/admin_roles.gd`) : `CREATOR_ROLES`, `CREATOR_TOOLS`, `CREATOR_WITHHELD_ACTIONS`.
  `opens_dev_tool()` est la seule décision : le serveur (`PlayerServer.is_action_allowed`, sur les rôles
  vérifiés par Horizon), la roue et la touche de vol du client (sur son propre jeton, pour l'affichage) et la
  page des commandes la partagent.
- Ajouter un outil au créateur : l'ajouter à `CREATOR_TOOLS` ; lui retirer une action de cet outil :
  `CREATOR_WITHHELD_ACTIONS`. Tests : `test/unit/test_dev_tool_gate.gd`.
