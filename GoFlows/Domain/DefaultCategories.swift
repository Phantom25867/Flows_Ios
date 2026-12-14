import Foundation

/// Yerleşik kategoriler ve alt kategoriler (Android `DefaultCategoriesSeeder` ile birebir).
/// Kategori adı anahtarı kategori kimliğidir; alt kategori kimliği "<kategori>_<anahtar>" biçimindedir
/// ve aynı zamanda çeviri anahtarıdır.
enum DefaultCategories {
    struct Seed {
        let id: String
        let type: TransactionType
        let icon: String
        let color: String
        let subCategories: [(key: String, icon: String)]
    }

    static let seeds: [Seed] = [
        Seed(id: "exp_dining", type: .EXPENSE, icon: "restaurant", color: "#D97A66", subCategories: [
            ("groceries", "shopping_cart"), ("restaurants", "restaurant"), ("cafes", "coffee"), ("online_food", "delivery_dining"), ("nightlife", "nightlife"), ("other", "more_horiz")
        ]),
        Seed(id: "exp_housing", type: .EXPENSE, icon: "home", color: "#9B87C5", subCategories: [
            ("rent_mortgage", "home"), ("dues", "apartment"), ("electricity", "bolt"), ("gas_heating", "local_fire_department"), ("water_waste", "water_drop"), ("internet_tv", "wifi"), ("mobile_phone", "smartphone"), ("renovation_furniture", "chair"), ("home_services", "cleaning_services"), ("other", "more_horiz")
        ]),
        Seed(id: "exp_transport", type: .EXPENSE, icon: "directions_car", color: "#D99A48", subCategories: [
            ("fuel_ev_charging", "local_gas_station"), ("public_transit", "directions_bus"), ("taxi_rideshare", "local_taxi"), ("parking_tolls", "local_parking"), ("maintenance_repair", "build"), ("insurance_registration", "verified_user"), ("loan_leasing", "car_rental"), ("other", "more_horiz")
        ]),
        Seed(id: "exp_shopping", type: .EXPENSE, icon: "shopping_bag", color: "#C77F54", subCategories: [
            ("apparel_footwear", "checkroom"), ("electronics_software", "devices"), ("cosmetics_personal_care", "face"), ("hair_salon", "content_cut"), ("other", "more_horiz")
        ]),
        Seed(id: "exp_subscriptions", type: .EXPENSE, icon: "subscriptions", color: "#8674B8", subCategories: [
            ("streaming_media", "live_tv"), ("cloud_productivity", "cloud"), ("memberships", "card_membership"), ("other", "more_horiz")
        ]),
        Seed(id: "exp_health", type: .EXPENSE, icon: "health_and_safety", color: "#C86F72", subCategories: [
            ("pharmacy_medicine", "medication"), ("doctor_dentist", "medical_services"), ("sports_fitness", "fitness_center"), ("eyewear_medical_devices", "visibility"), ("other", "more_horiz")
        ]),
        Seed(id: "exp_lifestyle", type: .EXPENSE, icon: "celebration", color: "#A17CB7", subCategories: [
            ("flights_lodging", "flight"), ("cinema_concert_events", "confirmation_number"), ("hobbies_games", "sports_esports"), ("books_publications", "menu_book"), ("other", "more_horiz")
        ]),
        Seed(id: "exp_finance", type: .EXPENSE, icon: "account_balance", color: "#71869B", subCategories: [
            ("taxes_fees", "request_quote"), ("debt_loan_payments", "payments"), ("bank_fees_interest", "account_balance_wallet"), ("insurance", "security"), ("investments_savings", "savings"), ("other", "more_horiz")
        ]),
        Seed(id: "exp_family", type: .EXPENSE, icon: "family_restroom", color: "#C27B8B", subCategories: [
            ("education_courses", "school"), ("child_care", "child_care"), ("pets_vet", "pets"), ("gifts_donations", "card_giftcard"), ("child_support", "diversity_3"), ("other", "more_horiz")
        ]),
        Seed(id: "inc_salary", type: .INCOME, icon: "account_balance_wallet", color: "#4F9C78", subCategories: [
            ("primary_salary", "payments"), ("bonus_commission", "redeem"), ("overtime", "schedule"), ("other", "more_horiz")
        ]),
        Seed(id: "inc_business", type: .INCOME, icon: "work", color: "#5A9A9A", subCategories: [
            ("freelance", "laptop"), ("sales_trade", "storefront"), ("customer_collections", "receipt_long"), ("other", "more_horiz")
        ]),
        Seed(id: "inc_investments", type: .INCOME, icon: "trending_up", color: "#719B68", subCategories: [
            ("dividends", "paid"), ("interest_returns", "percent"), ("trading_profit", "candlestick_chart"), ("other", "more_horiz")
        ]),
        Seed(id: "inc_rental", type: .INCOME, icon: "key", color: "#9B8B62", subCategories: [
            ("residential", "home"), ("commercial_other", "business"), ("other", "more_horiz")
        ]),
        Seed(id: "inc_digital", type: .INCOME, icon: "devices", color: "#6386A1", subCategories: [
            ("apps_software", "apps"), ("content_royalties", "copyright"), ("products", "inventory_2"), ("other", "more_horiz")
        ]),
        Seed(id: "inc_benefits", type: .INCOME, icon: "volunteer_activism", color: "#9A718F", subCategories: [
            ("government_support", "account_balance"), ("pension_insurance", "elderly"), ("scholarships_education", "school"), ("child_support", "diversity_3"), ("other", "more_horiz")
        ]),
        Seed(id: "exp_general", type: .EXPENSE, icon: "more_horiz", color: "#84918D", subCategories: [
            ("uncategorized", "more_horiz")
        ]),
        Seed(id: "inc_other", type: .INCOME, icon: "more_horiz", color: "#84918D", subCategories: [
            ("gifts_allowance", "card_giftcard"), ("refunds_reimbursements", "currency_exchange"), ("miscellaneous", "attach_money")
        ]),
        Seed(id: "transfer", type: .TRANSFER, icon: "swap_horiz", color: "#5B8DEF", subCategories: [])
    ]

    private static let byId: [String: Seed] = Dictionary(uniqueKeysWithValues: seeds.map { ($0.id, $0) })

    static func seed(for id: String) -> Seed? { byId[id] }
}
