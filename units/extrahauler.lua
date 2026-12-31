return { extrahauler = { -- By jh_dreemur
  name                   = [[Hauler]],
  description            = [[Shielded Laser Riot/Assault Bot]],
  acceleration           = 0.75,
  brakeRate              = 1.2,
  buildPic               = [[cloakriot.png]],
  canGuard               = true,
  canMove                = true,
  canPatrol              = true,
  category               = [[LAND]],
  collisionVolumeOffsets = [[0 1 -1]],
  collisionVolumeScales  = [[26 36 26]],
  collisionVolumeType    = [[cylY]],
  selectionVolumeOffsets = [[0 0 0]],
  selectionVolumeScales  = [[68 68 68]],
  selectionVolumeType    = [[ellipsoid]],
  corpse                 = [[DEAD]],

  customParams           = {
    unit_class_tags = {sectiontags = "extraUnits", classtags = {"assault","riot"}},
    
    modelradius       = [[7]],
    cus_noflashlight  = 1,
    selection_scale   = 0.85,
    aim_lookahead     = 120,
    set_target_range_buffer = 35,
    normaltex = [[unittextures/spherebot_normals.dds]],

    outline_x = 80,
    outline_y = 80,
    outline_yoff = 15.5,
  },

  explodeAs              = [[SMALL_UNITEX]],
  footprintX             = 3,
  footprintZ             = 3,
  health                 = 820,
  iconType               = [[kbotriot]],
  idleAutoHeal           = 20,
  idleTime               = 150,
  leaveTracks            = true,
  maxSlope               = 36,
  maxWaterDepth          = 22,
  metalCost              = 350,
  movementClass          = [[KBOT3]],
  noChaseCategory        = [[TERRAFORM FIXEDWING SUB]],
  objectName             = [[Spherewarrior.s3o]],
  script                 = [[cloakriot.lua]],
  selfDestructAs         = [[SMALL_UNITEX]],

  sfxtypes               = {

    explosiongenerators = {
      [[custom:BEAMWEAPON_MUZZLE_RED]],
    },

  },

  sightDistance          = 350,
  speed                  = 52.5,
  trackOffset            = 0,
  trackStrength          = 8,
  trackStretch           = 1.25,
  trackType              = [[ComTrack]],
  trackWidth             = 20,
  turnRate               = 1710,
  upright                = true,

  weapons                = {

    {
      def                = [[LASER]],
      accurateLeading    = 1,
      badTargetCategory  = [[FIXEDWING]],
      onlyTargetCategory = [[FIXEDWING LAND SINK TURRET SHIP SWIM FLOAT GUNSHIP HOVER]],
    },
       {
      def = [[SHIELD]],
    },

  },

  weaponDefs             = {

     LASER = {
      name                    = [[Laser Blaster]],
      areaOfEffect            = 8,
      cegTag                  = [[laser_cannon_trail_thin]],
      coreThickness           = 0.5,
      craterBoost             = 0,
      craterMult              = 0,

      customParams        = {
        light_camera_height = 1200,
        light_radius = 120,
      },
      
      damage                  = {
        default = (8.48)*3,
      },

      duration                = 0.02,
      explosionGenerator      = [[custom:BEAMWEAPON_HIT_RED]],
      fireStarter             = 50,
      heightMod               = 1,
      impactOnly              = true,
      impulseBoost            = 0,
      impulseFactor           = 0.4,
      interceptedByShieldType = 1,
      leadLimit               = 0,
      noSelfDamage            = true,
      range                   = 310,
      reloadtime              = 0.1,
      rgbColor                = [[1 0 0]],
      soundHit                = [[weapon/laser/lasercannon_hit]],
      soundStart              = [[weapon/laser/small_laser_fire2]],
      soundTrigger            = true,
      thickness               = 2.55,
      tolerance               = 10000,
      turret                  = true,
      weaponType              = [[LaserCannon]],
      weaponVelocity          = 870,
    },
    SHIELD      = {
      name                    = [[Energy Shield]],

      damage                  = {
        default = 10,
      },

      exteriorShield          = true,
      shieldAlpha             = 0.2,
      shieldBadColor          = [[1 0.1 0.1 1]],
      shieldGoodColor         = [[0.1 0.1 1 1]],
      shieldInterceptType     = 3,
      shieldPower             = 1550,
      shieldPowerRegen        = 18,
      shieldPowerRegenEnergy  = 0,
      shieldRadius            = 90,
      shieldRepulser          = false,
      shieldStartingPower     = 1200,
      smartShield             = true,
      visibleShield           = false,
      visibleShieldRepulse    = false,
      weaponType              = [[Shield]],
    },



  },

  featureDefs            = {

    DEAD  = {
      blocking         = true,
      featureDead      = [[HEAP]],
      footprintX       = 2,
      footprintZ       = 2,
      object           = [[spherewarrior_dead.s3o]],
    },

    HEAP  = {
      blocking         = false,
      footprintX       = 2,
      footprintZ       = 2,
      object           = [[debris3x3a.s3o]],
    },

  },

} }