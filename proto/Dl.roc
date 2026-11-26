## Dialects named by nominal types, for the type-directed variant.
import Sb
import Duck

Dl :: {}.{
	Pg :: {}.{
		config : {} -> Sb.Cfg
		config = |{}| Sb.cfg_of(Sb.pg, [])
	}

	Lite :: {}.{
		config : {} -> Sb.Cfg
		config = |{}| Sb.cfg_of(Sb.lite, [])
	}

	## Defined outside the core: the core is unchanged.
	DuckT :: {}.{
		config : {} -> Sb.Cfg
		config = |{}| Duck.config({})
	}
}
