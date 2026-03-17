with params as
(
  select '@param_mtm_date_' as param_mtm_date
) 
,qtr as 
(
  select 
      to_date(quarter_start_date_id,'yyyyMMdd') as quarter_start_date,
      to_date(quarter_end_date_id,'yyyyMMdd') as quarter_end_date,    
      quarter_short_label,
      date_diff(to_date(quarter_end_date_id,'yyyyMMdd'),to_date(quarter_start_date_id,'yyyyMMdd'))+1 as num_days
  from edl_prod.eds.dim_quarter_static
  where to_date(quarter_end_date_id,'yyyyMMdd')> current_date()
  order by quarter_start_date_id
)
,ftc as 
(
    select
        trade_id,
        trade_component_id,
        counterparty_name,
        region,                
        case when region like '%VIC%' then 'VIC' 
             when region like '%NSW%' then 'NSW' 
             when region like '%QLD%' then 'QLD' 
             when region like '%SA%' then 'SA' 
             else 'STTM'
        end as trade_region,
        instrument,                        
        case when upper(instrument) like '%COMMODITY%' then 'SWAP' 
             else upper(instrument)
        end as trade_instrument_name ,                
        option_call_put as option_type,
        buy_sell as buy_sell,
        trade_date,
        option_start_date,
        option_end_date as exercise_date,
        premium_rate,
        component_leg,
        start_date,
        end_date,
        trade_volume as volume,
        strike_price,
        option_status as exercise_status,
        end_date as settlement_date,
        abs(total_energy)as total_energy,
        abs(total_energy*strike_price) as notional_amt
    from edl_prod.eds.fact_trade_component
    where active_ind = 'Y'
    and commodity = 'Gas' 
    and gas_agreement_type = 'Gas Derivative'
    and trade_volume IS NOT NULL
    and trade_status = 'Contract'
    and exchange= 'OTC'
    and abs(total_energy) > 0
)
,fwd_price as 
(
    select
       a.price_date, 
       a.instrument, 
       a.region,            
       case when a.region like '%VIC%' then 'VIC' 
           when a.region like '%NSW%' then 'NSW' 
           when a.region like '%QLD%' then 'QLD'
           when a.region like '%SA%' then 'SA'
           else 'STTM'
       end as trade_region,                
       a.term_label, 
       a.forward_price_provider,  
       a.period_type, 
       a.start_date, 
       a.end_date, 
       a.settlement_price as market_price -- TODO : CONFIRM COLUMN
   from edl_prod.eds.fact_gas_forward_price_quote a
   where price_date = (select max(price_date) from edl_prod.eds.fact_gas_forward_price_quote where price_date <= (select to_date(param_mtm_date, 'yyyyMMdd') from params) 
                       and forward_price_provider = 'GFI')
   AND forward_price_provider = 'GFI'
   AND settlement_price  > '0.01'
   and upper(period_type) = 'QUARTER'
   order by a.region, 
            a.end_date
)
,fwd_price_rnk as
(
    select 
     trade_region,
     market_price,
     row_number() over (partition by trade_region order by end_date desc) as rn
    from (
        select 
            case when a.region like '%VIC%' then 'VIC' 
                when a.region like '%NSW%' then 'NSW' 
                when a.region like '%QLD%' then 'QLD'
                when a.region like '%SA%' then 'SA'
                else 'STTM'
            end as trade_region, 
            a.end_date, 
            a.settlement_price as market_price -- TODO : CONFIRM COLUMN
        from edl_prod.eds.fact_gas_forward_price_quote a
        where price_date = (select max(price_date) from edl_prod.eds.fact_gas_forward_price_quote where price_date <= (select to_date(param_mtm_date, 'yyyyMMdd') from params) 
                            and forward_price_provider = 'GFI')
        AND forward_price_provider = 'GFI'
        AND settlement_price > '0.01'
        and upper(period_type) = 'QUARTER'
     )
)
,counterpty as 
(
  select distinct(counterpty) as counterparty
          ,lei  
  from edl_prod.raw_refdata.etrm_counterpty_ms
  where lei <> 'NULL' 
  and active_ind = 'Y'
  order by counterparty
)
,ftc_prem as 
(
  select trade_component_id,
         component_leg,
         'AUD' optionpremiumcurrency,
         to_date(start_date, 'yyyyMMdd') AS premium_payment_date,
         sum(premium_amount) AS PREMIUM                
 from edl_prod.eds.fact_trade_component 
 where active_ind = 'Y'
 and upper(trade_type) IN ('OPTION PREMIUM', 'PREMIUM')
 group by trade_component_id,
          component_leg,
          to_date(start_date, 'yyyyMMdd')
)
,ftc_broker as
(
  select trade_id,
         counterparty_category,
         min(counterparty_name) as broker_name
  from edl_prod.eds.fact_trade_component 
  where active_ind = 'Y'
  and upper(counterparty_category) = 'WHOLESALE BROKER'
  and upper(commodity) = 'GAS'
  group by trade_id, counterparty_category
)
,ds_gas as
(
  select b.trade_id,
         b.trade_component_id, 
         b.counterparty_name,
         b.trade_region,
         b.trade_instrument_name,
         b.buy_sell,
         b.trade_date,
         b.option_type,
         b.option_start_date,
         b.exercise_date,
         prem.premium,
         prem.optionpremiumcurrency,
         prem.premium_payment_date,
         b.strike_price,
         -- Use COALESCE to fallback to latest price when quarter-specific price is not available
         coalesce(c.market_price, c_latest.market_price) as market_price,
         b.total_energy,
         b.Notional_Amt,
         b.start_date,
         b.end_date,
         b.exercise_status,
         b.settlement_date,
         d.lei,
         broker.broker_name,        
         case 
             when buy_sell='Buy' and option_type = 'Put' and COALESCE(c.market_price, c_latest.market_price)<=b.strike_price 
                 then sum((b.volume * a.num_days*b.strike_price) - (b.volume * a.num_days*COALESCE(c.market_price, c_latest.market_price)))
                 
             when buy_sell='Sell' and option_type = 'Put' and COALESCE(c.market_price, c_latest.market_price)<=b.strike_price 
                 then (sum((b.volume * a.num_days*b.strike_price) - (b.volume * a.num_days*COALESCE(c.market_price, c_latest.market_price))))*-1
             
             when option_type = 'Put' and COALESCE(c.market_price, c_latest.market_price)>b.strike_price 
                 then 0
             
             when buy_sell='Buy' and option_type = 'Call' and COALESCE(c.market_price, c_latest.market_price)>=b.strike_price 
                 then sum((b.volume * a.num_days*COALESCE(c.market_price, c_latest.market_price)) - (b.volume * a.num_days*b.strike_price))
                 
             when buy_sell='Sell' and option_type = 'Call' and COALESCE(c.market_price, c_latest.market_price)>=b.strike_price 
                 then (sum((b.volume * a.num_days*COALESCE(c.market_price, c_latest.market_price)) - (b.volume * a.num_days*b.strike_price)))*-1
             
             when option_type = 'Call' and COALESCE(c.market_price, c_latest.market_price)<b.strike_price 
                 then 0
             else sum((b.volume * a.num_days*COALESCE(c.market_price, c_latest.market_price)) - (b.volume * a.num_days*b.strike_price))
                 
         end as mtm,        
         case 
             when option_type = 'Put' and COALESCE(c.market_price, c_latest.market_price)<=b.strike_price 
                 then -1.0
             when option_type = 'Put' and COALESCE(c.market_price, c_latest.market_price)>b.strike_price 
                 then 0.0001            
             when option_type = 'Call' and COALESCE(c.market_price, c_latest.market_price)>=b.strike_price 
                 then 1.0
             when option_type = 'Call' and COALESCE(c.market_price, c_latest.market_price)<b.strike_price 
                 then 0.0001
             else NULL
        end as option_delta        
 from qtr a            
 left join ftc b on quarter_start_date between start_date and end_date        
 -- Original price join (for quarters within price data range)
 left join fwd_price c on b.trade_region=c.trade_region and a.quarter_short_label = c.term_label        
 -- Additional join for latest available price (for trades extending beyond price data)
 left join fwd_price_rnk c_latest on b.trade_region = c_latest.trade_region and c_latest.rn = 1        
 left join counterpty d on b.counterparty_name=d.counterparty
 left join ftc_prem prem on prem.trade_component_id = b.trade_component_id
 and b.component_leg = prem.component_leg        
 left join ftc_broker broker on b.trade_id = broker.trade_id        
 where b.trade_component_id is not null        
 group by b.trade_id,
          b.trade_component_id, 
          b.counterparty_name,
          b.trade_region,
          b.trade_instrument_name,
          b.buy_sell,
          b.trade_date,
          b.option_type,
          b.option_start_date,
          b.exercise_date,
          prem.premium,
          prem.optionpremiumcurrency,
          prem.premium_payment_date,
          b.strike_price,
          coalesce(c.market_price, c_latest.market_price),
          b.total_energy,
          b.notional_amt,
          b.start_date,
          b.end_date,
          b.exercise_status,
          b.settlement_date,
          d.lei,
          broker_name       
 order by b.trade_component_id,
          b.counterparty_name
)
,agg_ds as 
(
 select trade_id,
        trade_component_id,
        counterparty_name,
        trade_region,
        trade_instrument_name,
        buy_sell,
        trade_date,
        option_type,
        option_start_date,
        exercise_date,
        premium,
        optionpremiumcurrency,
        premium_payment_date,
        strike_price,
        total_energy,
        notional_amt,
        start_date,
        end_date,
        exercise_status,
        settlement_date,
        lei,
        sum(mtm) as mtm,
        avg(option_delta) as option_delta,
        broker_name
 from ds_gas
 group by trade_id,
          trade_component_id,
          counterparty_name,
          trade_region,
          trade_instrument_name,
          buy_sell,
          trade_date,
          option_type,
          option_start_date,
          exercise_date,
          premium,
          optionpremiumcurrency,
          premium_payment_date,
          strike_price,
          total_energy,
          notional_amt,
          start_date,
          end_date,
          exercise_status,
          settlement_date,
          lei,
          broker_name
)
select case 
        when trade_component_id = '359488' then 'GD10019'
        when trade_component_id = '363737' then 'GD10020'
        when trade_component_id = '367849' then 'GD10021'
        when trade_component_id = '368204' then 'GD10022'
        when trade_component_id = '368205' then 'GD10023'
        when trade_component_id = '392074' then 'GD10027'
        when trade_component_id = '393947' then 'GD10029'
        when trade_component_id = '414808' then 'GD10031'
        else trade_component_id 
       end as TRADEID,
       'Commodity:Energy:NatGas:Swap:Cash' as UPI,
       lei as NonReportingPartyLEI,
       counterparty_name as NameOfOtherCounterParty,
       'N' as Cleared,
       '' as ClearingVenueLEI,
       '' as NameOfClearingVenue,
       '' as ClearingMemberLEI,
       '' as NameOfClearingMember,
       start_date as STARTDATE,
       end_date as MATURITYDATE,
       mtm as MTM,
       'AUD' as MTMCurrency,
       substr(buy_sell,1,1) as COUNTERPARTYSIDE,
       date_format(to_date(trade_date, 'dd/MMM/yy'), 'yyyy-MM-dd') || 'T00:00:00Z' AS EXECUTIONDATETIME,
       case when upper(trade_instrument_name) not in ('SWAP','CAP') then trade_instrument_name
            else null 
       end as OptionType,
       case when upper(trade_instrument_name) <> 'SWAP' then option_type
           else null 
       end as OptionExerciseType,
       case when upper(trade_instrument_name) <> 'SWAP' then exercise_date
           else null 
       end as OptionExpirationDate,
       case when upper(trade_instrument_name) <> 'SWAP' then Premium
           else null 
       end as OPTIONPREMIUM,
       case when upper(trade_instrument_name) <> 'SWAP' then optionpremiumcurrency
           else null 
       end as OptionPremiumCurrency,
       case when upper(trade_instrument_name) <> 'SWAP' then strike_price 
           else null 
       end as OPTIONSTRIKEPRICE,
       case when upper(trade_instrument_name) <> 'SWAP' then option_delta 
           else null 
       end as OPTIONDELTA,    
       notional_amt as NOTIONALAMOUNT,
       'AUD' as NotionalCurrency,
       'GJ' as QuantityUnit,
       total_energy as QUANTITY,
       '' as Grade,
       case when trade_region = 'VIC' then 'Declared_Wholesale_Gas_Market'
           else 'STTM_Ex_Ante_Market_Price'
       end as Underlying,
       'Other' as UNDERLYINGSOURCE,
       'C' as SETTLEMENTMETHOD,
       'U' as Collateralisation,
       '' as COLLATERALVALUE,
       '' as COLLATERALCURRENCY,
       'N' as COLLATERALPORTFOLIO,
       'Y' as HEDGINGTRANSACTION,
       '' as UpfrontFee,
       '' as UpfrontFeeCurrency,
       'MTH' as PaymentFrequency,
       '' as DeliveryPointorZone,
       '' as DeliveryStartDateTime,
       '' as DeliveryEndDateTime,
       '' as DERIVATIVECAPACITY,
       case when trade_date = case when date_format(current_date, 'EEEE') = 'Monday' then date_sub(current_date, 3)
                                   else date_sub(current_date, 1)
                              end then 'N'
            else 'V'
       end as Action_Type,
       case when upper(trade_instrument_name) <> 'SWAP' then 'CommodityOption' 
           else 'CommoditySwap' end as PRODUCTTYPE,
       trade_id as SRC_TRADE_ID,
       trade_component_id as SRC_TRADE_COMPONENT_ID,
       PREMIUM_PAYMENT_DATE,
       BROKER_NAME    
from agg_ds
order by src_trade_id,src_trade_component_id




